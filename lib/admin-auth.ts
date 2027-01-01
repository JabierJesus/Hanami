import { createClient } from "@/lib/supabase/server";
import {
  authorizeWithClient,
  type AdminRole,
} from "@/lib/admin-role";
import { supabaseServer } from "@/lib/supabase-server";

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

export async function requirePosLocation(locationId: string) {
  const access = await requirePos();
  if (!access.authorized || !access.userId) return { ...access, locationAuthorized: false };
  if (access.role === "admin") return { ...access, locationAuthorized: true };
  const { data, error } = await supabaseServer.rpc("employee_can_access_location", { p_user_id: access.userId, p_location_id: locationId });
  return { ...access, locationAuthorized: !error && data === true };
}
