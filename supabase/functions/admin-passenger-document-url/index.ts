import { createClient } from "npm:@supabase/supabase-js@2";
import {
  createAdminDocumentAccessHandler,
  type AdminDocumentClient,
} from "../_shared/admin_document_access.ts";

function requireClient(client: ReturnType<typeof createClient>): AdminDocumentClient {
  return {
    auth: {
      getUser: (token) => client.auth.getUser(token),
    },
    rpc: (name, args) => client.rpc(name, args),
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
      createClient(url, anonKey, {
        auth: { autoRefreshToken: false, persistSession: false },
        global: { headers: { Authorization: `Bearer ${token}` } },
      }),
    ),
  createServiceClient: (url, serviceKey) =>
    requireClient(
      createClient(url, serviceKey, {
        auth: { autoRefreshToken: false, persistSession: false },
      }),
    ),
});

if (import.meta.main) {
  Deno.serve(handler);
}
