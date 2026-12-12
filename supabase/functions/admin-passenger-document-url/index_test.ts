import {
  type AdminDocumentClient,
  createAdminDocumentAccessHandler,
} from "../_shared/admin_document_access.ts";

const documentId = "ce000000-0000-4000-8000-000000000001";

function request(token = "valid-token"): Request {
  return new Request("http://localhost/admin-passenger-document-url", {
    method: "POST",
    headers: {
      authorization: `Bearer ${token}`,
      "content-type": "application/json",
    },
    body: JSON.stringify({ document_id: documentId }),
  });
}

Deno.test("audits administrator access before creating a short-lived URL", async () => {
  const calls: string[] = [];
  const userClient: AdminDocumentClient = {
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
    storage: {
      from: () => ({
        createSignedUrl: async (_path, ttl, options) => {
          calls.push(`sign:${ttl}:${options.download}`);
          return {
            data: { signedUrl: "https://private.example/signed-token" },
            error: null,
          };
        },
      }),
    },
  };
  const serviceClient: AdminDocumentClient = {
    ...userClient,
    storage: {
      from: () => ({
        createSignedUrl: async (_path, ttl, options) => {
          calls.push(`sign:${ttl}:${options.download}`);
          return {
            data: { signedUrl: "https://private.example/signed-token" },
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
  const response = await handler(request());

  if (response.status !== 200) {
    throw new Error(`Expected 200, got ${response.status}`);
  }
  if (
    calls.join(",") !==
      "authenticate,record_passenger_document_access,service-client,sign:60:true"
  ) {
    throw new Error(`Unexpected operation order: ${calls.join(",")}`);
  }
  if (response.headers.get("cache-control") !== "no-store") {
    throw new Error("Signed document responses must not be cached");
  }
});

Deno.test("rejects an invalid administrator JWT before issuing access", async () => {
  let serviceClientCreated = false;
  const userClient: AdminDocumentClient = {
    auth: {
      getUser: async () => ({
        data: { user: null },
        error: { message: "invalid token" },
      }),
    },
    rpc: async () => ({ data: null, error: null }),
    storage: {
      from: () => ({
        createSignedUrl: async () => ({
          data: null,
          error: null,
        }),
      }),
    },
  };

  const handler = createAdminDocumentAccessHandler({
    getEnvironment: () => "configured",
    createUserClient: () => userClient,
    createServiceClient: () => {
      serviceClientCreated = true;
      return userClient;
    },
  });
  const response = await handler(request("invalid-token"));

  if (response.status !== 401 || serviceClientCreated) {
    throw new Error("Invalid JWT must not reach service-role storage access");
  }
});
