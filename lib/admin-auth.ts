import { createClient } from "@/lib/supabase/server";
import {
  authorizeWithClient,
  type AdminRole,
} from "@/lib/admin-role";

export type { AdminRole } from "@/lib/admin-role";
export { authorizeWithClient } from "@/lib/admin-role";

export async function requireRole(
  allowedRoles: readonly AdminRole[]
) {
  const supabase = await createClient();

  return authorizeWithClient(supabase, allowedRoles);
}

export async function requireAdmin() {
  return requireRole(["admin"]);
}

export async function requirePos() {
  return requireRole(["admin", "pos"]);
}
