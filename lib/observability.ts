type LogFields = Record<string, string | number | boolean | null | undefined>;

export function structuredLog(event: string, fields: LogFields = {}) {
  const safe = Object.fromEntries(
    Object.entries(fields).filter(([, value]) => value !== undefined),
  );
  console.log(JSON.stringify({ event, ...safe }));
}

export function structuredError(event: string, error: unknown, fields: LogFields = {}) {
  const message = error instanceof Error ? error.message : "unknown error";
  console.error(JSON.stringify({
    event,
    ...fields,
    error: message.slice(0, 300),
  }));
}
