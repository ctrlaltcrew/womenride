import assert from "node:assert/strict";
import test from "node:test";
import {
  detectPassengerDocumentMime,
  isPassengerDocumentObjectKey,
  isPassengerDocumentUploadKey,
  MAX_PASSENGER_DOCUMENT_BYTES,
  sha256Hex,
} from "./passenger_documents.ts";
import { createPassengerDocumentValidationHandler } from "./passenger_document_validation.ts";
import { createAdminDocumentAccessHandler } from "./admin_document_access.ts";

test("detects allowed file types from bytes rather than claimed MIME", () => {
  assert.equal(
    detectPassengerDocumentMime(
      Uint8Array.from([0xff, 0xd8, 0xff, 0x00]),
    ),
    "image/jpeg",
  );
  assert.equal(
    detectPassengerDocumentMime(
      Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    ),
    "image/png",
  );
  assert.equal(
    detectPassengerDocumentMime(
      new TextEncoder().encode("%PDF-1.7"),
    ),
    "application/pdf",
  );
  assert.equal(
    detectPassengerDocumentMime(new TextEncoder().encode("not an identity file")),
    null,
  );
});

test("checks upload paths are scoped to one user and pending application", () => {
  assert.equal(
    isPassengerDocumentObjectKey(
      "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/file.png",
      "ce000000-0000-4000-8000-000000000001",
      "ce000000-0000-4000-8000-000000000002",
      "synthetic_identity_document",
    ),
    true,
  );
  assert.equal(
    isPassengerDocumentUploadKey(
      "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/validated-ce000000-0000-4000-8000-000000000003.pdf",
      "ce000000-0000-4000-8000-000000000001",
      "ce000000-0000-4000-8000-000000000002",
      "synthetic_identity_document",
    ),
    false,
  );
  assert.equal(
    isPassengerDocumentObjectKey(
      "other-user/app/passenger/synthetic_identity_document/file.png",
      "ce000000-0000-4000-8000-000000000001",
      "app",
      "synthetic_identity_document",
    ),
    false,
  );
  assert.equal(MAX_PASSENGER_DOCUMENT_BYTES, 10 * 1024 * 1024);
});

test("hashes validated content without exposing the bytes", async () => {
  assert.equal(
    await sha256Hex(new TextEncoder().encode("synthetic")),
    "b3cc0475bb78a5026098858e9889acf666d31062d513d303314eca31d36e72f2",
  );
});

test("administrator access is audited before short-lived signing", async () => {
  const calls = [];
  const userClient = {
    auth: {
      getUser: async () => {
        calls.push("authenticate");
        return { data: { user: { id: "admin-id" } }, error: null };
      },
    },
    rpc: async (name) => {
      calls.push(name);
      return {
        data: {
          storage_bucket: "identity-documents",
          storage_path: "user/app/identity_document/file.pdf",
        },
        error: null,
      };
    },
    storage: { from: () => ({}) },
  };
  const serviceClient = {
    auth: userClient.auth,
    rpc: userClient.rpc,
    storage: {
      from: () => ({
        createSignedUrl: async (_path, ttl, options) => {
          calls.push(`sign:${ttl}:${options.download}`);
          return {
            data: { signedUrl: "https://private.example/short-lived" },
            error: null,
          };
        },
      }),
    },
  };
  const handler = createAdminDocumentAccessHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => {
      calls.push("service-client");
      return serviceClient;
    },
  });
  const response = await handler(
    new Request("http://localhost/admin-passenger-document-url", {
      method: "POST",
      headers: {
        authorization: "Bearer valid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        document_id: "ce000000-0000-4000-8000-000000000001",
      }),
    }),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(
    calls,
    [
      "authenticate",
      "record_passenger_document_access",
      "service-client",
      "sign:60:true",
    ],
  );
  assert.equal(response.headers.get("cache-control"), "no-store");
});

test("invalid JWTs cannot use the service-role signer", async () => {
  let serviceClientCreated = false;
  const userClient = {
    auth: {
      getUser: async () => ({
        data: { user: null },
        error: { message: "invalid token" },
      }),
    },
    rpc: async () => ({ data: null, error: null }),
    storage: { from: () => ({}) },
  };
  const handler = createAdminDocumentAccessHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => {
      serviceClientCreated = true;
      return userClient;
    },
  });
  const response = await handler(
    new Request("http://localhost/admin-passenger-document-url", {
      method: "POST",
      headers: {
        authorization: "Bearer invalid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        document_id: "ce000000-0000-4000-8000-000000000001",
      }),
    }),
  );
  assert.equal(response.status, 401);
  assert.equal(serviceClientCreated, false);
});

test("validation attaches only a reserved server copy of the exact downloaded bytes", async () => {
  const operations = [];
  const sourceBytes = new TextEncoder().encode("%PDF-1.7 original");
  let currentSource = sourceBytes;
  let uploaded;
  let attachedPath;
  const userClient = {
    getUser: async () => "ce000000-0000-4000-8000-000000000001",
    hasPendingApplication: async () => true,
    findAttachedDocument: async () => null,
    download: async () => {
      operations.push("download");
      return currentSource.slice();
    },
    attach: async (_verificationId, _documentType, path) => {
      operations.push("attach");
      attachedPath = path;
      return "ce000000-0000-4000-8000-000000000003";
    },
  };
  const serviceClient = {
    reserve: async ({ p_storage_path: path }) => {
      operations.push("reserve");
      currentSource = new TextEncoder().encode("%PDF-1.7 raced replacement");
      assert.match(path, /\/validated-[0-9a-f-]{36}\.pdf$/);
      return true;
    },
    upload: async (path, bytes, mimeType) => {
      operations.push("upload");
      uploaded = { path, bytes: bytes.slice(), mimeType };
      return true;
    },
    record: async (args) => {
      operations.push("record");
      assert.equal(args.p_storage_path, uploaded.path);
      assert.equal(args.p_byte_size, sourceBytes.byteLength);
      assert.equal(args.p_mime_type, "application/pdf");
      assert.equal(args.p_content_sha256, await sha256Hex(sourceBytes));
      return true;
    },
    abort: async () => {
      operations.push("abort");
      return true;
    },
    deleteValidated: async () => {
      operations.push("delete-validated");
      return true;
    },
    deleteOriginal: async (path) => {
      operations.push("delete-original");
      assert.equal(path, "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf");
      return true;
    },
  };
  const handler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => serviceClient,
  });
  const response = await handler(
    new Request("http://localhost/validate-passenger-document", {
      method: "POST",
      headers: {
        authorization: "Bearer valid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        verification_id: "ce000000-0000-4000-8000-000000000002",
        document_type: "synthetic_identity_document",
        storage_path: "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf",
      }),
    }),
  );

  assert.equal(response.status, 201);
  assert.equal(response.headers.get("cache-control"), "no-store");
  assert.deepEqual(
    operations,
    ["download", "reserve", "upload", "record", "attach", "delete-original"],
  );
  assert.deepEqual(uploaded.bytes, sourceBytes);
  assert.equal(uploaded.mimeType, "application/pdf");
  assert.equal(attachedPath, uploaded.path);
  assert.notEqual(attachedPath, "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf");
});

test("validation rejects foreign paths before storage access", async () => {
  let downloaded = false;
  let serviceClientCreated = false;
  const handler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => ({
      getUser: async () => "ce000000-0000-4000-8000-000000000001",
      hasPendingApplication: async () => true,
      findAttachedDocument: async () => null,
      download: async () => {
        downloaded = true;
        return new TextEncoder().encode("%PDF-1.7");
      },
      attach: async () => null,
    }),
    createServiceClient: () => {
      serviceClientCreated = true;
      throw new Error("must not create a service client for a foreign path");
    },
  });
  const response = await handler(
    new Request("http://localhost/validate-passenger-document", {
      method: "POST",
      headers: {
        authorization: "Bearer valid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        verification_id: "ce000000-0000-4000-8000-000000000002",
        document_type: "synthetic_identity_document",
        storage_path: "ce000000-0000-4000-8000-000000000099/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf",
      }),
    }),
  );

  assert.equal(response.status, 400);
  assert.equal(downloaded, false);
  assert.equal(serviceClientCreated, false);
});

test("validation rejects invalid authentication and non-pending applications", async () => {
  let serviceClientCreated = false;
  const makeRequest = () =>
    new Request("http://localhost/validate-passenger-document", {
      method: "POST",
      headers: {
        authorization: "Bearer invalid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        verification_id: "ce000000-0000-4000-8000-000000000002",
        document_type: "synthetic_identity_document",
        storage_path: "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf",
      }),
    });
  const invalidAuthHandler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => ({
      getUser: async () => null,
      hasPendingApplication: async () => true,
      findAttachedDocument: async () => null,
      download: async () => new TextEncoder().encode("%PDF-1.7"),
      attach: async () => null,
    }),
    createServiceClient: () => {
      serviceClientCreated = true;
      throw new Error("invalid authentication must not use service access");
    },
  });
  const invalidAuthResponse = await invalidAuthHandler(makeRequest());
  assert.equal(invalidAuthResponse.status, 401);
  assert.equal(serviceClientCreated, false);

  const nonPendingHandler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => ({
      getUser: async () => "ce000000-0000-4000-8000-000000000001",
      hasPendingApplication: async () => false,
      findAttachedDocument: async () => null,
      download: async () => {
        throw new Error("non-pending applications must not download files");
      },
      attach: async () => null,
    }),
    createServiceClient: () => {
      serviceClientCreated = true;
      throw new Error("non-pending applications must not use service access");
    },
  });
  const nonPendingResponse = await nonPendingHandler(makeRequest());
  assert.equal(nonPendingResponse.status, 403);
  assert.equal(serviceClientCreated, false);
});

test("validation returns the existing attachment and retries source cleanup idempotently", async () => {
  const operations = [];
  const handler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => ({
      getUser: async () => "ce000000-0000-4000-8000-000000000001",
      hasPendingApplication: async () => {
        throw new Error("an attached application may already be under review");
      },
      findAttachedDocument: async () => {
        operations.push("find-attached");
        return "ce000000-0000-4000-8000-000000000003";
      },
      download: async () => {
        throw new Error("an existing attachment must not be revalidated");
      },
      attach: async () => {
        throw new Error("an existing attachment must not be duplicated");
      },
    }),
    createServiceClient: () => ({
      reserve: async () => {
        throw new Error("an existing attachment needs no reservation");
      },
      upload: async () => {
        throw new Error("an existing attachment needs no copy");
      },
      record: async () => {
        throw new Error("an existing attachment needs no receipt");
      },
      abort: async () => {
        throw new Error("an existing attachment needs no abort");
      },
      deleteValidated: async () => {
        throw new Error("an existing attachment must not be deleted");
      },
      deleteOriginal: async () => {
        operations.push("delete-original");
        return true;
      },
    }),
  });
  const response = await handler(
    new Request("http://localhost/validate-passenger-document", {
      method: "POST",
      headers: {
        authorization: "Bearer valid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        verification_id: "ce000000-0000-4000-8000-000000000002",
        document_type: "synthetic_identity_document",
        storage_path: "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf",
      }),
    }),
  );

  assert.equal(response.status, 200);
  assert.deepEqual(operations, ["find-attached", "delete-original"]);
});

test("validation fails closed on invalid content and service failures", async () => {
  const request = () =>
    new Request("http://localhost/validate-passenger-document", {
      method: "POST",
      headers: {
        authorization: "Bearer valid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        verification_id: "ce000000-0000-4000-8000-000000000002",
        document_type: "synthetic_identity_document",
        storage_path: "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf",
      }),
    });
  const makeHandler = (overrides = {}) =>
    createPassengerDocumentValidationHandler({
      getEnvironment: () => "configured",
      createUserClient: () => ({
        getUser: async () => "ce000000-0000-4000-8000-000000000001",
        hasPendingApplication: async () => true,
        findAttachedDocument: async () => null,
        download: async () => overrides.bytes,
        attach: async () => "document-id",
      }),
      createServiceClient: () => ({
        reserve: async () => overrides.reserve ?? true,
        upload: async () => overrides.upload ?? true,
        record: async () => overrides.record ?? true,
        abort: async () => overrides.abort === undefined ? true : overrides.abort,
        deleteValidated: async () => overrides.deleteValidated ?? true,
        deleteOriginal: async () => overrides.deleteOriginal ?? true,
      }),
    });

  const invalidMimeResponse = await makeHandler({
    bytes: new TextEncoder().encode("not a document"),
  })(request());
  assert.equal(invalidMimeResponse.status, 415);

  const oversizedBytes = new Uint8Array(10 * 1024 * 1024 + 1);
  oversizedBytes.set([0x25, 0x50, 0x44, 0x46, 0x2d]);
  const oversizedResponse = await makeHandler({ bytes: oversizedBytes })(request());
  assert.equal(oversizedResponse.status, 413);

  const reserveFailureResponse = await makeHandler({
    bytes: new TextEncoder().encode("%PDF-1.7"),
    reserve: false,
  })(request());
  assert.equal(reserveFailureResponse.status, 409);

  const uploadFailureResponse = await makeHandler({
    bytes: new TextEncoder().encode("%PDF-1.7"),
    upload: false,
  })(request());
  assert.equal(uploadFailureResponse.status, 503);

  const recordFailureResponse = await makeHandler({
    bytes: new TextEncoder().encode("%PDF-1.7"),
    record: false,
  })(request());
  assert.equal(recordFailureResponse.status, 422);

  const cleanupFailureResponse = await makeHandler({
    bytes: new TextEncoder().encode("%PDF-1.7"),
    deleteOriginal: false,
  })(request());
  assert.equal(cleanupFailureResponse.status, 503);

  const storageCleanupFailureResponse = await makeHandler({
    bytes: new TextEncoder().encode("%PDF-1.7"),
    record: false,
    deleteValidated: false,
  })(request());
  assert.equal(storageCleanupFailureResponse.status, 503);

  const abortRpcFailureResponse = await makeHandler({
    bytes: new TextEncoder().encode("%PDF-1.7"),
    upload: false,
    abort: null,
  })(request());
  assert.equal(abortRpcFailureResponse.status, 503);
});

test("rejected validation and cleanup calls recover safely", async () => {
  const request = () =>
    new Request("http://localhost/validate-passenger-document", {
      method: "POST",
      headers: {
        authorization: "Bearer valid-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        verification_id: "ce000000-0000-4000-8000-000000000002",
        document_type: "synthetic_identity_document",
        storage_path: "ce000000-0000-4000-8000-000000000001/ce000000-0000-4000-8000-000000000002/passenger/synthetic_identity_document/source.pdf",
      }),
    });

  for (const failure of ["upload", "record", "attach"]) {
    const calls = [];
    const userClient = {
      getUser: async () => "ce000000-0000-4000-8000-000000000001",
      hasPendingApplication: async () => true,
      findAttachedDocument: async () => null,
      download: async () => new TextEncoder().encode("%PDF-1.7 synthetic"),
      attach: async () => {
        calls.push("attach");
        if (failure === "attach") throw new Error("synthetic attach failure");
        return "document-id";
      },
    };
    const serviceClient = {
      reserve: async () => true,
      upload: async () => {
        calls.push("upload");
        if (failure === "upload") throw new Error("synthetic upload failure");
        return true;
      },
      record: async () => {
        calls.push("record");
        if (failure === "record") throw new Error("synthetic receipt failure");
        return true;
      },
      abort: async () => {
        calls.push("abort");
        return true;
      },
      deleteValidated: async () => {
        calls.push("delete-validated");
        return true;
      },
      deleteOriginal: async () => true,
    };
    const handler = createPassengerDocumentValidationHandler({
      getEnvironment: () => "configured",
      createUserClient: () => userClient,
      createServiceClient: () => serviceClient,
    });

    const response = await handler(request());
    const expectedStatus = failure === "upload"
      ? 503
      : failure === "record"
      ? 422
      : 409;
    assert.equal(response.status, expectedStatus);
    assert.deepEqual(calls.slice(-2), ["abort", "delete-validated"]);
    assert.equal(calls.includes("delete-original"), false);
  }

  for (const cleanupFailure of ["abort", "deleteValidated"]) {
    let validatedDeleteAttempted = false;
    const handler = createPassengerDocumentValidationHandler({
      getEnvironment: () => "configured",
      createUserClient: () => ({
        getUser: async () => "ce000000-0000-4000-8000-000000000001",
        hasPendingApplication: async () => true,
        findAttachedDocument: async () => null,
        download: async () => new TextEncoder().encode("%PDF-1.7 synthetic"),
        attach: async () => null,
      }),
      createServiceClient: () => ({
        reserve: async () => true,
        upload: async () => true,
        record: async () => false,
        abort: async () => {
          if (cleanupFailure === "abort") {
            throw new Error("synthetic abort failure");
          }
          return true;
        },
        deleteValidated: async () => {
          validatedDeleteAttempted = true;
          if (cleanupFailure === "deleteValidated") {
            throw new Error("synthetic Storage failure");
          }
          return true;
        },
        deleteOriginal: async () => true,
      }),
    });

    const response = await handler(request());
    assert.equal(response.status, 503);
    assert.equal(
      validatedDeleteAttempted,
      cleanupFailure === "deleteValidated",
    );
  }
});
