const http = require("node:http");
const { version } = require("../package.json");

const server = http.createServer((req, res) => {
  if (req.method !== "GET") {
    res.setHeader("Allow", "GET");
    res.writeHead(405);
    return res.end(JSON.stringify({ error: "Method not allowed" }));
  }

  if (req.url === "/health") {
    res.writeHead(200, { "Content-Type": "application/json" });
    return res.end(JSON.stringify({ status: "healthy" }));
  }

  if (req.url === "/") {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    return res.end(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>DevOps Practicum 2026</title>
  <style>
    * { box-sizing: border-box; }
    body {
      margin: 0; min-height: 100vh;
      display: grid; place-items: center;
      background: #0b1120; color: #e5e7eb;
      font-family: Arial, sans-serif; padding: 24px;
    }
    main {
      width: min(620px, 100%); padding: 42px;
      background: #151f32; border: 1px solid #263650;
      border-radius: 18px;
    }
    .tag { color: #38bdf8; font-size: 13px; letter-spacing: 2px; }
    h1 { font-size: 34px; margin: 18px 0 10px; }
    p { color: #9caec5; line-height: 1.6; }
    .status {
      margin-top: 30px; padding: 18px;
      background: #102d2b; border-radius: 12px;
      color: #4ade80;
    }
    .details {
      display: flex; justify-content: space-between;
      border-bottom: 1px solid #29384e;
      padding: 15px 0; gap: 12px;
    }
    .details span:first-child { color: #9caec5; }
    footer { margin-top: 28px; color: #718096; font-size: 12px; }
  </style>
</head>
<body>
  <main>
    <div class="tag">CLOUD INFRASTRUCTURE • CI/CD</div>
    <h1>DevOps Practicum 2026</h1>
    <p>Your application has been deployed using GitHub Actions, Docker, AWS EC2 and Docker Swarm.</p>
    <div class="status">● Application is running</div>
    <div class="details"><span>Application</span><strong>DevOps Project</strong></div>
    <div class="details"><span>Version</span><strong>${version}</strong></div>
    <div class="details"><span>Deployment</span><strong>Successful</strong></div>
    <div class="details"><span>Container Platform</span><strong>Docker Swarm</strong></div>
    <footer>DevOps Practicum 2026 • Automated Deployment</footer>
  </main>
</body>
</html>`);
  }

  res.writeHead(404, { "Content-Type": "application/json" });
  res.end(JSON.stringify({ error: "Not found" }));
});

if (require.main === module) {
  server.listen(3000, "0.0.0.0", () => {
    console.log("Server running on port 3000");
  });
}

module.exports = server;
