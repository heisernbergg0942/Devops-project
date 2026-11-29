const assert = require("node:assert/strict");
const { setTimeout: delay } = require("node:timers/promises");

async function verifyHealth(baseUrl) {
  const response = await fetch(new URL("/health", baseUrl), {
    signal: AbortSignal.timeout(3000)
  });
  assert.equal(response.status, 200, "/health: unexpected HTTP status");
  assert.equal(response.headers.get("content-type"), "application/json", "/health: unexpected content type");
  assert.deepEqual(await response.json(), { status: "healthy" }, "/health: unexpected JSON body");
}

async function smokeTest(baseUrl, attempts = 15) {
  for (let attempt = 1; attempt <= attempts; attempt++) {
    try {
      await verifyHealth(baseUrl);
      break;
    } catch (error) {
      if (attempt === attempts) throw error;
      console.log(`Health not ready (${attempt}/${attempts}); retrying`);
      await delay(1000);
    }
  }
}

if (require.main === module) {
  assert.ok(process.env.APP_URL, "Set APP_URL to the running container URL");
  smokeTest(process.env.APP_URL).then(() => {
    console.log("Container /health smoke check passed");
  }).catch((error) => {
    console.error(error.message);
    process.exitCode = 1;
  });
}

module.exports = { smokeTest };
