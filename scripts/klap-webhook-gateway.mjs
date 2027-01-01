import http from "node:http";

const listenPort = Number(process.env.KLAP_GATEWAY_PORT || 8787);
const target = "http://127.0.0.1:3000";

const server = http.createServer(async (request, response) => {
  const url = new URL(request.url || "/", "http://127.0.0.1");
  if (request.method !== "POST" || !url.pathname.startsWith("/api/webhooks/klap")) {
    response.writeHead(404, { "content-type": "application/json" });
    response.end(JSON.stringify({ error: "not found" }));
    return;
  }

  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  const upstream = await fetch(`${target}${url.pathname}${url.search}`, {
    method: "POST",
    headers: {
      "content-type": request.headers["content-type"] || "application/json",
      apikey: request.headers.apikey || "",
    },
    body: Buffer.concat(chunks),
  });
  response.writeHead(upstream.status, {
    "content-type": upstream.headers.get("content-type") || "application/json",
  });
  response.end(Buffer.from(await upstream.arrayBuffer()));
});

server.listen(listenPort, "127.0.0.1", () => {
  console.log(`Klap webhook gateway listening on 127.0.0.1:${listenPort}`);
});
