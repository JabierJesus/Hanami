export type KlapWebhookEvent = "validation" | "confirm" | "reject";

export function buildKlapWebhookUrl(
  baseUrl: string,
  event: KlapWebhookEvent,
  bypass?: string,
) {
  const url = new URL(`${baseUrl}/api/webhooks/klap`);
  url.searchParams.set("event", event);

  if (bypass !== undefined) {
    if (!bypass.trim()) throw new Error("Vercel webhook bypass is not configured");
    url.searchParams.set("x-vercel-protection-bypass", bypass.trim());
  }

  return url.toString();
}
