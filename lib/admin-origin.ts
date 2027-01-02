export function isAllowedAdminMutationOrigin(
  origin: string | null,
  internalOrigin: string,
  trustedHostOrigin: string | null,
) {
  return Boolean(origin && (origin === internalOrigin || origin === trustedHostOrigin));
}
