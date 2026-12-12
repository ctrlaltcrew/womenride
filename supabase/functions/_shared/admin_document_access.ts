const SIGNED_URL_TTL_SECONDS = 60;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

type AuthResponse = {
  data: { user: { id: string } | null };
  error: { message?: string } | null;
};

type RpcResponse = {
  data: unknown;
  error: { message?: string } | null;
};

type SignedUrlResponse = {
  data: { signedUrl: string } | null;
  error: { message?: string } | null;
};

export interface AdminDocumentClient {
  auth: {
    getUser(token: string): Promise<AuthResponse>;
  };
  rpc(
    name: "record_passenger_document_access",
    args: { p_document_id: string },
  ): Promise<RpcResponse>;
  storage: {
    from(bucket: string): {
      createSignedUrl(
        path: string,
        expiresIn: number,
        options: { download: boolean },
      ): Promise<SignedUrlResponse>;
    };
  };
}

interface HandlerDependencies {
  getEnvironment(name: string): string | undefined;
  createUserClient(
    url: string,
    anonKey: string,
    token: string,
  ): AdminDocumentClient;
  createServiceClient(url: string, serviceKey: string): AdminDocumentClient;
}

interface PassengerDocumentAccess {
  storage_bucket: "identity-documents";
  storage_path: string;
}

function isPassengerDocumentAccess(
  value: unknown,
): value is PassengerDocumentAccess {
  return typeof value === "object" &&
    value !== null &&
    "storage_bucket" in value &&
    value.storage_bucket === "identity-documents" &&
    "storage_path" in value &&
    typeof value.storage_path === "string";
}

function jsonResponse(body: unknown, status: number): Response {
  return Response.json(body, { status, headers: corsHeaders });
}

function parseDocumentId(body: unknown): string | null {
  if (typeof body !== "object" || body === null || !("document_id" in body)) {
    return null;
  }
  return typeof body.document_id === "string" &&
      /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
        .test(body.document_id)
    ? body.document_id
    : null;
}

export function createAdminDocumentAccessHandler(
  dependencies: HandlerDependencies,
): (request: Request) => Promise<Response> {
  return async (request: Request): Promise<Response> => {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders });
    }
    if (request.method !== "POST") {
      return jsonResponse({ error: "Method not allowed" }, 405);
    }

    const tokenMatch = request.headers.get("authorization")?.match(
      /^Bearer ([^\s]+)$/,
    );
    if (!tokenMatch) {
      return jsonResponse({ error: "Authentication required" }, 401);
    }

    const supabaseUrl = dependencies.getEnvironment("SUPABASE_URL");
    const anonKey = dependencies.getEnvironment("SUPABASE_ANON_KEY");
    const serviceKey = dependencies.getEnvironment("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !anonKey || !serviceKey) {
      return jsonResponse({ error: "Document access is unavailable" }, 503);
    }

    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ error: "Invalid request body" }, 400);
    }

    const documentId = parseDocumentId(body);
    if (!documentId) {
      return jsonResponse({ error: "Invalid document identifier" }, 400);
    }

    const userClient = dependencies.createUserClient(
      supabaseUrl,
      anonKey,
      tokenMatch[1],
    );
    const { data: authData, error: authError } = await userClient.auth.getUser(
      tokenMatch[1],
    );
    if (authError || !authData.user) {
      return jsonResponse({ error: "Authentication required" }, 401);
    }

    const { data: access, error: accessError } = await userClient.rpc(
      "record_passenger_document_access",
      { p_document_id: documentId },
    );
    if (accessError || !isPassengerDocumentAccess(access)) {
      return jsonResponse({ error: "Document access is not authorized" }, 403);
    }

    const serviceClient = dependencies.createServiceClient(
      supabaseUrl,
      serviceKey,
    );
    const { data: signedUrlData, error: signedUrlError } = await serviceClient
      .storage
      .from(access.storage_bucket)
      .createSignedUrl(access.storage_path, SIGNED_URL_TTL_SECONDS, {
        download: true,
      });
    if (signedUrlError || !signedUrlData?.signedUrl) {
      return jsonResponse(
        { error: "Document could not be made available" },
        503,
      );
    }

    return jsonResponse({
      signed_url: signedUrlData.signedUrl,
      expires_in_seconds: SIGNED_URL_TTL_SECONDS,
    }, 200);
  };
}
