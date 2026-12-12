import {
  createPassengerDocumentValidationHandler,
  type PassengerDocumentValidationServiceClient,
  type PassengerDocumentValidationUserClient,
} from "../_shared/passenger_document_validation.ts";

const userId = "ce000000-0000-4000-8000-000000000001";
const verificationId = "ce000000-0000-4000-8000-000000000002";
const documentType = "synthetic_identity_document";
const sourcePath =
  `${userId}/${verificationId}/passenger/${documentType}/source.pdf`;

function assert(condition: boolean, message: string): asserts condition {
  if (!condition) {
    throw new Error(message);
  }
}

function makeRequest(
  token = "valid-token",
  path = sourcePath,
): Request {
  return new Request("http://localhost/validate-passenger-document", {
    method: "POST",
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({
      verification_id: verificationId,
      document_type: documentType,
      storage_path: path,
    }),
  });
}

Deno.test("copies and attaches the exact validated bytes at a reserved path", async () => {
  const operations: string[] = [];
  const originalBytes = new TextEncoder().encode("%PDF-1.7 synthetic");
  let uploadedBytes: Uint8Array | undefined;
  let attachedPath = "";
  let reservedPath = "";
  const userClient: PassengerDocumentValidationUserClient = {
    getUser: async () => userId,
    hasPendingApplication: async () => true,
    findAttachedDocument: async () => null,
    download: async () => {
      operations.push("download");
      return originalBytes.slice();
    },
    attach: async (_verificationId, _documentType, path) => {
      operations.push("attach");
      attachedPath = path;
      assert(
        path === reservedPath,
        "attached path must match the validated copy",
      );
      return "ce000000-0000-4000-8000-000000000003";
    },
  };
  const serviceClient: PassengerDocumentValidationServiceClient = {
    reserve: async ({ p_storage_path: path }) => {
      operations.push("reserve");
      assert(
        /\/validated-[0-9a-f-]{36}\.pdf$/.test(path),
        "path must be server-generated",
      );
      reservedPath = path;
      return true;
    },
    upload: async (_path, bytes) => {
      operations.push("upload");
      uploadedBytes = bytes.slice();
      return true;
    },
    record: async ({ p_storage_path: path }) => {
      operations.push("record");
      assert(
        path === reservedPath,
        "receipt path must match the validated copy",
      );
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
      assert(path === sourcePath, "only the original upload should be removed");
      return true;
    },
  };
  const handler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => serviceClient,
  });

  const response = await handler(makeRequest());
  assert(response.status === 201, "valid synthetic PDF should attach");
  assert(
    operations.join(",") ===
      "download,reserve,upload,record,attach,delete-original",
    "reservation and immutable copy must precede receipt and attachment",
  );
  assert(uploadedBytes !== undefined, "server copy upload should complete");
  assert(
    new TextDecoder().decode(uploadedBytes) ===
      new TextDecoder().decode(originalBytes),
    "the server copy must contain the exact bytes that were validated",
  );
  assert(
    attachedPath !== sourcePath,
    "the mutable upload path must not be attached",
  );
});

Deno.test("rejects foreign paths before creating a service client", async () => {
  let serviceClientCreated = false;
  const userClient: PassengerDocumentValidationUserClient = {
    getUser: async () => userId,
    hasPendingApplication: async () => true,
    findAttachedDocument: async () => null,
    download: async () => new TextEncoder().encode("%PDF-1.7"),
    attach: async () => null,
  };
  const handler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => {
      serviceClientCreated = true;
      throw new Error("service client must not be created");
    },
  });
  const response = await handler(
    makeRequest(
      "valid-token",
      `ce000000-0000-4000-8000-000000000099/${verificationId}/passenger/${documentType}/source.pdf`,
    ),
  );

  assert(response.status === 400, "foreign path must be rejected");
  assert(
    !serviceClientCreated,
    "foreign path must not use service-role access",
  );
});

Deno.test("rolls back reservation and validated object when record or attach fails", async () => {
  const operations: string[] = [];
  let reservedPath = "";
  const userClient: PassengerDocumentValidationUserClient = {
    getUser: async () => userId,
    hasPendingApplication: async () => true,
    findAttachedDocument: async () => null,
    download: async () => new TextEncoder().encode("%PDF-1.7 synthetic"),
    attach: async () => {
      operations.push("attach");
      return null;
    },
  };
  const serviceClient: PassengerDocumentValidationServiceClient = {
    reserve: async ({ p_storage_path: path }) => {
      operations.push("reserve");
      reservedPath = path;
      return true;
    },
    upload: async () => {
      operations.push("upload");
      return true;
    },
    record: async () => {
      operations.push("record");
      return true;
    },
    abort: async ({ p_storage_path: path }) => {
      operations.push("abort");
      assert(path === reservedPath, "abort must target the failed copy path");
      return true;
    },
    deleteValidated: async (path) => {
      operations.push("delete-validated");
      assert(
        path === reservedPath,
        "deleteValidated must target the failed copy",
      );
      return true;
    },
    deleteOriginal: async () => {
      operations.push("delete-original");
      return true;
    },
  };
  const handler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => serviceClient,
  });

  const response = await handler(makeRequest());
  assert(
    response.status === 409,
    "failed attach should return 409 after cleanup",
  );
  assert(
    operations.join(",") ===
      "reserve,upload,record,attach,abort,delete-validated",
    "abort must release DB state before deleting the unattached validated copy",
  );
});

Deno.test("fails closed with 503 when cleanup cannot be confirmed and preserves attached docs", async () => {
  let deletedValidated = false;
  let deletedOriginal = false;
  const cleanupFailHandler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => ({
      getUser: async () => userId,
      hasPendingApplication: async () => true,
      findAttachedDocument: async () => null,
      download: async () => new TextEncoder().encode("%PDF-1.7 synthetic"),
      attach: async () => null,
    }),
    createServiceClient: () => ({
      reserve: async () => true,
      upload: async () => true,
      record: async () => false,
      abort: async () => null,
      deleteValidated: async () => {
        deletedValidated = true;
        return true;
      },
      deleteOriginal: async () => true,
    }),
  });
  const cleanupFailResponse = await cleanupFailHandler(makeRequest());
  assert(
    cleanupFailResponse.status === 503,
    "unconfirmed abort must fail closed with 503",
  );
  assert(
    !deletedValidated,
    "Storage deletion must not run when DB abort fails",
  );

  const alreadyAttachedHandler = createPassengerDocumentValidationHandler({
    getEnvironment: () => "configured",
    createUserClient: () => ({
      getUser: async () => userId,
      hasPendingApplication: async () => true,
      findAttachedDocument: async () => "ce000000-0000-4000-8000-000000000003",
      download: async () => new TextEncoder().encode("%PDF-1.7 synthetic"),
      attach: async () => null,
    }),
    createServiceClient: () => ({
      reserve: async () => true,
      upload: async () => true,
      record: async () => true,
      abort: async () => false,
      deleteValidated: async () => {
        deletedValidated = true;
        return true;
      },
      deleteOriginal: async () => {
        deletedOriginal = true;
        return true;
      },
    }),
  });
  const attachedResponse = await alreadyAttachedHandler(makeRequest());
  assert(
    attachedResponse.status === 200,
    "already-attached copy should recover idempotently",
  );
  assert(
    !deletedValidated,
    "already-attached validated copy must never be deleted",
  );
  assert(
    deletedOriginal,
    "original mutable upload should be cleaned up on recovery",
  );
});

Deno.test("recovers from rejected validation and cleanup operations", async () => {
  for (const failure of ["upload", "record", "attach"] as const) {
    const operations: string[] = [];
    const userClient: PassengerDocumentValidationUserClient = {
      getUser: async () => userId,
      hasPendingApplication: async () => true,
      findAttachedDocument: async () => null,
      download: async () => new TextEncoder().encode("%PDF-1.7 synthetic"),
      attach: async () => {
        operations.push("attach");
        if (failure === "attach") {
          throw new Error("synthetic attach failure");
        }
        return "document-id";
      },
    };
    const serviceClient: PassengerDocumentValidationServiceClient = {
      reserve: async () => true,
      upload: async () => {
        operations.push("upload");
        if (failure === "upload") {
          throw new Error("synthetic upload failure");
        }
        return true;
      },
      record: async () => {
        operations.push("record");
        if (failure === "record") {
          throw new Error("synthetic receipt failure");
        }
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
      deleteOriginal: async () => true,
    };
    const handler = createPassengerDocumentValidationHandler({
      getEnvironment: () => "configured",
      createUserClient: () => userClient,
      createServiceClient: () => serviceClient,
    });

    const response = await handler(makeRequest());
    const expectedStatus = failure === "upload"
      ? 503
      : failure === "record"
      ? 422
      : 409;
    assert(
      response.status === expectedStatus,
      `${failure} failure should retain its expected response after cleanup`,
    );
    assert(
      operations.slice(-2).join(",") === "abort,delete-validated",
      `${failure} failure must clear the exact reservation before deletion`,
    );
  }

  for (const cleanupFailure of ["abort", "deleteValidated"] as const) {
    let validatedDeleteAttempted = false;
    const handler = createPassengerDocumentValidationHandler({
      getEnvironment: () => "configured",
      createUserClient: () => ({
        getUser: async () => userId,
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

    const response = await handler(makeRequest());
    assert(
      response.status === 503,
      `${cleanupFailure} failure must return 503`,
    );
    assert(
      validatedDeleteAttempted === (cleanupFailure === "deleteValidated"),
      "do not delete the validated object unless the database abort is confirmed",
    );
  }
});
