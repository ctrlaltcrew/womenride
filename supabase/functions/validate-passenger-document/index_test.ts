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
      assert(path === reservedPath, "attached path must match the validated copy");
      return "ce000000-0000-4000-8000-000000000003";
    },
  };
  const serviceClient: PassengerDocumentValidationServiceClient = {
    reserve: async ({ p_storage_path: path }) => {
      operations.push("reserve");
      assert(/\/validated-[0-9a-f-]{36}\.pdf$/.test(path), "path must be server-generated");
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
      assert(path === reservedPath, "receipt path must match the validated copy");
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
    operations.join(",") === "download,reserve,upload,record,attach,delete-original",
    "reservation and immutable copy must precede receipt and attachment",
  );
  assert(uploadedBytes !== undefined, "server copy upload should complete");
  assert(
    new TextDecoder().decode(uploadedBytes) ===
      new TextDecoder().decode(originalBytes),
    "the server copy must contain the exact bytes that were validated",
  );
  assert(attachedPath !== sourcePath, "the mutable upload path must not be attached");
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
  assert(!serviceClientCreated, "foreign path must not use service-role access");
});
