import {
  createServerClient,
  type CookieOptions,
} from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";
import { authorizeWithClient } from "@/lib/admin-role";
import { supabaseCookieOptions } from "@/lib/supabase/cookie-options";
import { isAllowedAdminMutationOrigin } from "@/lib/admin-origin";
import { resolveBrandFromHostname } from "@/lib/brand-config";

export async function proxy(request: NextRequest) {
  let response = NextResponse.next({
    request,
  });

  const refreshedCookies: Array<{
    name: string;
    value: string;
    options: CookieOptions;
  }> = [];

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
    {
      cookieOptions: supabaseCookieOptions(process.env.NEXT_PUBLIC_SUPABASE_URL),
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value }) => {
            request.cookies.set(name, value);
          });

          refreshedCookies.push(...cookiesToSet);

          response = NextResponse.next({
            request,
          });

          cookiesToSet.forEach(({ name, value, options }) => {
            response.cookies.set(name, value, options);
          });
        },
      },
    }
  );

  function redirectWithRefreshedCookies(url: URL) {
    const redirect = NextResponse.redirect(url);

    for (const cookie of refreshedCookies) {
      redirect.cookies.set(
        cookie.name,
        cookie.value,
        cookie.options
      );
    }

    return redirect;
  }

  const isAdminRoute =
    request.nextUrl.pathname.startsWith("/admin") &&
    !request.nextUrl.pathname.startsWith("/api/");

  const isAdminApi = request.nextUrl.pathname.startsWith("/api/admin/");
  if (isAdminApi && ["POST", "PUT", "PATCH", "DELETE"].includes(request.method)) {
    const origin = request.headers.get("origin");
    const host = request.headers.get("host");
    const trustedHostOrigin = host && resolveBrandFromHostname(host)
      ? `${request.nextUrl.protocol}//${host}`
      : null;
    if (!isAllowedAdminMutationOrigin(origin, request.nextUrl.origin, trustedHostOrigin)) {
      return NextResponse.json({ error: "Origen no autorizado" }, { status: 403 });
    }
  }

  const isLoginPage =
    request.nextUrl.pathname === "/admin/login";

  if (isAdminRoute) {
    const isPosPage =
      request.nextUrl.pathname === "/admin/pos" ||
      request.nextUrl.pathname.startsWith("/admin/pos/");

    const authorization = await authorizeWithClient(
      supabase,
      isPosPage ? ["admin", "pos"] : ["admin"]
    );

    if (isLoginPage) {
      if (authorization.authorized) {
        return redirectWithRefreshedCookies(
          new URL(
            authorization.role === "pos"
              ? "/admin/pos"
              : "/admin",
            request.url
          )
        );
      }

      return response;
    }

    if (!authorization.authenticated) {
      const url = request.nextUrl.clone();

      url.pathname = "/admin/login";
      url.searchParams.set(
        "redirect",
        request.nextUrl.pathname
      );

      return redirectWithRefreshedCookies(url);
    }

    if (!authorization.authorized) {
      return redirectWithRefreshedCookies(
        new URL("/", request.url)
      );
    }
  }

  return response;
}

export const config = {
  matcher: [
    "/admin/:path*",
    "/api/admin/:path*",
  ],
};
