import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  type AdminDocumentClient,
  createAdminDocumentAccessHandler,
} from "../_shared/admin_document_access.ts";
import type { PassengerEdgeDatabase } from "../_shared/passenger_database.ts";

function requireClient(
  client: SupabaseClient<PassengerEdgeDatabase>,
): AdminDocumentClient {
  return {
    auth: {
      getUser: (token) => client.auth.getUser(token),
    },
    rpc: async (name, args) => await client.rpc(name, args),
    storage: {
      from: (bucket) => ({
        createSignedUrl: (path, expiresIn, options) =>
          client.storage.from(bucket).createSignedUrl(
            path,
            expiresIn,
            options,
          ),
      }),
    },
  };
}

export const handler = createAdminDocumentAccessHandler({
  getEnvironment: (name) => Deno.env.get(name),
  createUserClient: (url, anonKey, token) =>
    requireClient(
      createClient<PassengerEdgeDatabase>(url, anonKey, {
        auth: { autoRefreshToken: false, persistSession: false },
        global: { headers: { Authorization: `Bearer ${token}` } },
      }),
    ),
  createServiceClient: (url, serviceKey) =>
    requireClient(
      createClient<PassengerEdgeDatabase>(url, serviceKey, {
        auth: { autoRefreshToken: false, persistSession: false },
      }),
    ),
});

if (import.meta.main) {
  Deno.serve(handler);
}
