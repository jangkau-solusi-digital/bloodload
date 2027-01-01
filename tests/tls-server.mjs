import { readFileSync } from "node:fs";
import http from "node:http";
import http2 from "node:http2";

const [certificateDir] = process.argv.slice(2);
const pem = (name) => readFileSync(`${certificateDir}/${name}.pem`);

const newCounters = () => ({ connections: 0, requests: 0, http2: 0, bodyBytes: 0 });
const counters = { tls: newCounters(), mtls: newCounters(), h2c: newCounters() };

function handler(name) {
  return (request, response) => {
    counters[name].requests += 1;
    if (request.httpVersionMajor === 2) counters[name].http2 += 1;
    request.on("data", (chunk) => {
      counters[name].bodyBytes += chunk.length;
    });
    request.on("end", () => {
      if (request.url === "/stall") return;
      if (request.url === "/drop") {
        (request.stream?.session ?? request.socket).destroy();
        return;
      }
      if (request.url === "/login") {
        response.setHeader("Set-Cookie", "session=demo; Path=/; Secure");
        response.setHeader("X-Session-Token", "token-1");
      }
      if (request.url === "/account") {
        const { cookie, authorization } = request.headers;
        response.statusCode = cookie === "session=demo" && authorization === "token-1" ? 200 : 401;
      }
      counters[name].lastHost = request.headers[":authority"] ?? request.headers.host;
      response.end("ok\n");
    });
  };
}

async function listen(server) {
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  return server.address().port;
}

async function start(name, server, connectionEvent) {
  server.on(connectionEvent, () => {
    counters[name].connections += 1;
  });
  server.on("sessionError", () => {});
  return listen(server);
}

const identity = { allowHTTP1: true, cert: pem("server"), key: pem("server-key") };
const clientAuth = { ...identity, ca: pem("ca"), requestCert: true, rejectUnauthorized: true };
const stats = http.createServer((_request, response) => {
  response.end(JSON.stringify(counters));
  for (const name of Object.keys(counters)) counters[name] = newCounters();
});

const ports = {
  tls: await start("tls", http2.createSecureServer(identity, handler("tls")), "secureConnection"),
  mtls: await start("mtls", http2.createSecureServer(clientAuth, handler("mtls")), "secureConnection"),
  h2c: await start("h2c", http2.createServer(handler("h2c")), "connection"),
  stats: await listen(stats),
};
console.log(`${ports.tls} ${ports.mtls} ${ports.h2c} ${ports.stats}`);
