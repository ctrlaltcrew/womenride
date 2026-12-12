import {
  detectPassengerDocumentMime,
  isPassengerDocumentObjectKey,
  isPassengerDocumentUploadKey,
  MAX_PASSENGER_DOCUMENT_BYTES,
  type PassengerDocumentMime,
  sha256Hex,
} from "./passenger_documents.ts";

type DocumentRequest = {
  verification_id: string;
  document_type: string;
  storage_path: string;
};

type ValidationArguments = {
  p_passenger_id: string;
  p_verification_id: string;
  p_document_type: string;
  p_storage_path: string;
  p_mime_type: PassengerDocumentMime;
  p_byte_size: number;
  p_content_sha256: string;
};

type ReservationArguments = Pick<
  ValidationArguments,
  "p_passenger_id" | "p_verification_id" | "p_document_type" | "p_storage_path"
>;

export interface PassengerDocumentValidationUserClient {
  getUser(token: string): Promise<string | null>;
  hasPendingApplication(
    userId: string,
    verificationId: string,
  ): Promise<boolean>;
  findAttachedDocument(
    userId: string,
    verificationId: string,
    documentType: string,
  ): Promise<string | null>;
  download(path: string): Promise<Uint8Array | null>;
  attach(
    verificationId: string,
    documentType: string,
    path: string,
    mimeType: PassengerDocumentMime,
    byteSize: number,
  ): Promise<string | null>;
}

export interface PassengerDocumentValidationServiceClient {
  reserve(args: ReservationArguments): Promise<boolean>;
  upload(
    path: string,
    bytes: Uint8Array,
    mimeType: PassengerDocumentMime,
  ): Promise<boolean>;
  record(args: ValidationArguments): Promise<boolean>;
  abort(args: ReservationArguments): Promise<boolean | null>;
  deleteValidated(path: string): Promise<boolean>;
  deleteOriginal(path: string): Promise<boolean>;
}

interface HandlerDependencies {
  getEnvironment(name: string): string | undefined;
  createUserClient(
    url: string,
    anonKey: string,
    token: string,
  ): PassengerDocumentValidationUserClient;
  createServiceClient(
    url: string,
    serviceKey: string,
  ): PassengerDocumentValidationServiceClient;
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

const extensionByMime: Record<PassengerDocumentMime, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "application/pdf": "pdf",
};

function jsonResponse(body: unknown, status: number): Response {
  return Response.json(body, { status, headers: corsHeaders });
}

async function recoverFailedValidation(options: {
  serviceClient: PassengerDocumentValidationServiceClient;
  userClient: PassengerDocumentValidationUserClient;
  userId: string;
  documentRequest: DocumentRequest;
  reservation: ReservationArguments;
  failureError: string;
  failureStatus: number;
}): Promise<Response> {
  const {
    serviceClient,
    userClient,
    userId,
    documentRequest,
    reservation,
    failureError,
    failureStatus,
  } = options;

  let aborted: boolean | null;
  try {
    aborted = await serviceClient.abort(reservation);
  } catch {
    aborted = null;
  }
  if (aborted === null) {
    return jsonResponse(
      { error: "Validated document cleanup is incomplete" },
      503,
    );
  }

  if (!aborted) {
    try {
      const existingDocumentId = await userClient.findAttachedDocument(
        userId,
        documentRequest.verification_id,
        documentRequest.document_type,
      );
      if (existingDocumentId) {
        if (!await serviceClient.deleteOriginal(documentRequest.storage_path)) {
          return jsonResponse(
            { error: "Original upload cleanup is incomplete" },
            503,
          );
        }
        return jsonResponse({ document_id: existingDocumentId }, 200);
      }
    } catch {
      return jsonResponse(
        { error: "Validated document cleanup is incomplete" },
        503,
      );
    }
    return jsonResponse(
      { error: "Validated document cleanup is incomplete" },
      503,
    );
  }

  let validatedObjectDeleted = false;
  try {
    validatedObjectDeleted = await serviceClient.deleteValidated(
      reservation.p_storage_path,
    );
  } catch {
    validatedObjectDeleted = false;
  }
  if (!validatedObjectDeleted) {
    return jsonResponse(
      { error: "Validated document cleanup is incomplete" },
      503,
    );
  }

  return jsonResponse({ error: failureError }, failureStatus);
}

function parseDocumentRequest(body: unknown): DocumentRequest | null {
  if (
    typeof body !== "object" ||
    body === null ||
    !("verification_id" in body) ||
    !("document_type" in body) ||
    !("storage_path" in body) ||
    typeof body.verification_id !== "string" ||
    typeof body.document_type !== "string" ||
    typeof body.storage_path !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(body.verification_id) ||
    !/^[a-z][a-z0-9_]{1,63}$/.test(body.document_type)
  ) {
    return null;
  }

  return {
    verification_id: body.verification_id,
    document_type: body.document_type,
    storage_path: body.storage_path,
  };
}

export function createPassengerDocumentValidationHandler(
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
      return jsonResponse({ error: "Document validation is unavailable" }, 503);
    }

    let body: unknown;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ error: "Invalid request body" }, 400);
    }

    const documentRequest = parseDocumentRequest(body);
    if (!documentRequest) {
      return jsonResponse({ error: "Invalid document request" }, 400);
    }

    const userClient = dependencies.createUserClient(
      supabaseUrl,
      anonKey,
      tokenMatch[1],
    );
    const userId = await userClient.getUser(tokenMatch[1]);
    if (!userId) {
      return jsonResponse({ error: "Authentication required" }, 401);
    }

    if (
      !isPassengerDocumentUploadKey(
        documentRequest.storage_path,
        userId,
        documentRequest.verification_id,
        documentRequest.document_type,
      )
    ) {
      return jsonResponse({ error: "Document path is invalid" }, 400);
    }

    const existingDocumentId = await userClient.findAttachedDocument(
      userId,
      documentRequest.verification_id,
      documentRequest.document_type,
    );
    if (existingDocumentId) {
      const serviceClient = dependencies.createServiceClient(
        supabaseUrl,
        serviceKey,
      );
      let originalObjectDeleted = false;
      try {
        originalObjectDeleted = await serviceClient.deleteOriginal(
          documentRequest.storage_path,
        );
      } catch {
        originalObjectDeleted = false;
      }
      if (!originalObjectDeleted) {
        return jsonResponse(
          { error: "Original upload cleanup is incomplete" },
          503,
        );
      }
      return jsonResponse({ document_id: existingDocumentId }, 200);
    }

    const applicationExists = await userClient.hasPendingApplication(
      userId,
      documentRequest.verification_id,
    );
    if (!applicationExists) {
      return jsonResponse(
        { error: "Pending passenger application not found" },
        403,
      );
    }

    const bytes = await userClient.download(documentRequest.storage_path);
    if (!bytes) {
      return jsonResponse({ error: "Owned document object not found" }, 403);
    }

    if (
      bytes.byteLength === 0 || bytes.byteLength > MAX_PASSENGER_DOCUMENT_BYTES
    ) {
      return jsonResponse({ error: "Document size is invalid" }, 413);
    }

    const mimeType = detectPassengerDocumentMime(bytes);
    if (!mimeType) {
      return jsonResponse(
        { error: "Document content type is unsupported" },
        415,
      );
    }

    const validatedPath =
      `${userId}/${documentRequest.verification_id}/passenger/` +
      `${documentRequest.document_type}/validated-${crypto.randomUUID()}.` +
      extensionByMime[mimeType];
    if (
      !isPassengerDocumentObjectKey(
        validatedPath,
        userId,
        documentRequest.verification_id,
        documentRequest.document_type,
      )
    ) {
      return jsonResponse({ error: "Validated document path is invalid" }, 500);
    }

    const serviceClient = dependencies.createServiceClient(
      supabaseUrl,
      serviceKey,
    );
    const reservation: ReservationArguments = {
      p_passenger_id: userId,
      p_verification_id: documentRequest.verification_id,
      p_document_type: documentRequest.document_type,
      p_storage_path: validatedPath,
    };
    if (!await serviceClient.reserve(reservation)) {
      return jsonResponse({ error: "Document validation is unavailable" }, 409);
    }

    const immutableBytes = bytes.slice();
    let uploaded = false;
    try {
      uploaded = await serviceClient.upload(
        validatedPath,
        immutableBytes,
        mimeType,
      );
    } catch {
      uploaded = false;
    }
    if (!uploaded) {
      return await recoverFailedValidation({
        serviceClient,
        userClient,
        userId,
        documentRequest,
        reservation,
        failureError: "Validated document could not be stored",
        failureStatus: 503,
      });
    }

    let contentSha256: string;
    try {
      contentSha256 = await sha256Hex(immutableBytes);
    } catch {
      return await recoverFailedValidation({
        serviceClient,
        userClient,
        userId,
        documentRequest,
        reservation,
        failureError: "Document validation could not be recorded",
        failureStatus: 503,
      });
    }
    const validation: ValidationArguments = {
      ...reservation,
      p_mime_type: mimeType,
      p_byte_size: immutableBytes.byteLength,
      p_content_sha256: contentSha256,
    };
    let recorded = false;
    try {
      recorded = await serviceClient.record(validation);
    } catch {
      recorded = false;
    }
    if (!recorded) {
      return await recoverFailedValidation({
        serviceClient,
        userClient,
        userId,
        documentRequest,
        reservation,
        failureError: "Document validation could not be recorded",
        failureStatus: 422,
      });
    }

    let documentId: string | null;
    try {
      documentId = await userClient.attach(
        documentRequest.verification_id,
        documentRequest.document_type,
        validatedPath,
        mimeType,
        immutableBytes.byteLength,
      );
    } catch {
      documentId = null;
    }
    if (!documentId) {
      return await recoverFailedValidation({
        serviceClient,
        userClient,
        userId,
        documentRequest,
        reservation,
        failureError: "Validated document could not be attached",
        failureStatus: 409,
      });
    }

    let originalObjectDeleted = false;
    try {
      originalObjectDeleted = await serviceClient.deleteOriginal(
        documentRequest.storage_path,
      );
    } catch {
      originalObjectDeleted = false;
    }
    if (!originalObjectDeleted) {
      return jsonResponse(
        { error: "Original upload cleanup is incomplete" },
        503,
      );
    }

    return jsonResponse({ document_id: documentId }, 201);
  };
}
