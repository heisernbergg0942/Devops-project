const assert = require("node:assert/strict");
const { before, after, test } = require("node:test");
const server = require("../src/server");
const { version } = require("../package.json");
const { smokeTest } = require("../scripts/ci/smoke-test");

let baseUrl;

before(async () => {
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  baseUrl = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  await new Promise((resolve, reject) => {
    server.close((error) => error ? reject(error) : resolve());
  });
});

test("GET / returns the DevOps dashboard", async () => {
  const response = await fetch(`${baseUrl}/`);
  const html = await response.text();

  assert.equal(response.status, 200);
  assert.match(response.headers.get("content-type"), /text\/html/);
  assert.match(html, /DevOps Practicum 2026/);
  assert.match(html, new RegExp(`Version</span><strong>${version}</strong>`));
  assert.match(html, /Application is running/);
  assert.match(html, /Docker Swarm/);
});

test("GET /health returns a healthy status", async () => {
  const response = await fetch(`${baseUrl}/health`);

  assert.equal(response.status, 200);
  assert.equal(response.headers.get("content-type"), "application/json");
  assert.deepEqual(await response.json(), { status: "healthy" });
});

test("unknown routes return a JSON 404", async () => {
  const response = await fetch(`${baseUrl}/not-found`);

  assert.equal(response.status, 404);
  assert.equal(response.headers.get("content-type"), "application/json");
  assert.deepEqual(await response.json(), { error: "Not found" });
});

test("the reusable container smoke check validates /health", async () => {
  await smokeTest(baseUrl, 1);
});

test("unsupported HTTP methods return 405", async () => {
  const response = await fetch(`${baseUrl}/health`, {
    method: "POST"
  });

  assert.equal(response.status, 405);
  assert.equal(response.headers.get("allow"), "GET");
  assert.deepEqual(await response.json(), {
    error: "Method not allowed"
  });
});
