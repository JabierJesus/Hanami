export function supabaseCookieOptions(supabaseUrl: string | undefined) {
  return {
    secure: supabaseUrl?.trim().toLowerCase().startsWith("https://") ?? false,
    httpOnly: true,
    sameSite: "lax" as const,
    path: "/",
  };
}
