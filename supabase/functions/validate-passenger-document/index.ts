import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import type { PassengerEdgeDatabase } from "../_shared/passenger_database.ts";
import {
  createPassengerDocumentValidationHandler,
  type PassengerDocumentValidationServiceClient,
  type PassengerDocumentValidationUserClient,
} from "../_shared/passenger_document_validation.ts";
import type { PassengerDocumentMime } from "../_shared/passenger_documents.ts";

function requireUserClient(
  client: SupabaseClient<PassengerEdgeDatabase>,
): PassengerDocumentValidationUserClient {
  return {
    getUser: async (token) => {
      const { data, error } = await client.auth.getUser(token);
      return error ? null : data.user?.id ?? null;
    },
    hasPendingApplication: async (userId, verificationId) => {
      const { data, error } = await client
        .from("identity_verifications")
        .select("id")
        .eq("id", verificationId)
        .eq("user_id", userId)
        .eq("target_role", "passenger")
        .eq("status", "pending")
        .maybeSingle();
      return !error && data !== null;
    },
    findAttachedDocument: async (userId, verificationId, documentType) => {
      const { data, error } = await client
        .from("passenger_documents")
        .select("id")
        .eq("passenger_id", userId)
        .eq("verification_id", verificationId)
        .eq("document_type", documentType)
        .maybeSingle();
      if (error) {
        throw error;
      }
      return data?.id ?? null;
    },
    download: async (path) => {
      const { data, error } = await client.storage
        .from("identity-documents")
        .download(path);
      return error || !data ? null : new Uint8Array(await data.arrayBuffer());
    },
    attach: async (verificationId, documentType, path, mimeType, byteSize) => {
      const { data, error } = await client.rpc("attach_passenger_document", {
        p_verification_id: verificationId,
        p_document_type: documentType,
        p_storage_path: path,
        p_mime_type: mimeType,
        p_byte_size: byteSize,
      });
      return error || typeof data !== "string" ? null : data;
    },
  };
}

async function removeStorageObject(
  client: SupabaseClient<PassengerEdgeDatabase>,
  path: string,
): Promise<boolean> {
  const { error } = await client.storage
    .from("identity-documents")
    .remove([path]);
  return !error;
}

function requireServiceClient(
  client: SupabaseClient<PassengerEdgeDatabase>,
): PassengerDocumentValidationServiceClient {
  return {
    reserve: async (args) => {
      const { error } = await client.rpc(
        "reserve_passenger_document_validation",
        args,
      );
      return !error;
    },
    upload: async (path, bytes, mimeType: PassengerDocumentMime) => {
      const { error } = await client.storage
        .from("identity-documents")
        .upload(path, bytes, { contentType: mimeType, upsert: false });
      return !error;
    },
    record: async (args) => {
      const { error } = await client.rpc(
        "record_passenger_document_validation",
        args,
      );
      return !error;
    },
    abort: async (args) => {
      const { data, error } = await client.rpc(
        "abort_passenger_document_validation",
        args,
      );
      return error || typeof data !== "boolean" ? null : data;
    },
    deleteValidated: (path) => removeStorageObject(client, path),
    deleteOriginal: (path) => removeStorageObject(client, path),
  };
}

export const handler = createPassengerDocumentValidationHandler({
  getEnvironment: (name) => Deno.env.get(name),
  createUserClient: (url, anonKey, token) =>
    requireUserClient(
      createClient<PassengerEdgeDatabase>(url, anonKey, {
        auth: { autoRefreshToken: false, persistSession: false },
        global: { headers: { Authorization: `Bearer ${token}` } },
      }),
    ),
  createServiceClient: (url, serviceKey) =>
    requireServiceClient(
      createClient<PassengerEdgeDatabase>(url, serviceKey, {
        auth: { autoRefreshToken: false, persistSession: false },
      }),
    ),
});

if (import.meta.main) {
  Deno.serve(handler);
}
