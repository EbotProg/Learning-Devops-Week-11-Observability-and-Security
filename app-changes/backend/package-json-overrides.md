Added to the backend `package.json` (top level), then `npm install` to update `package-lock.json`:

```json
"overrides": {
  "@fastify/busboy": "3.2.1",
  "follow-redirects": "1.16.2"
}
```

Both are transitive dependencies of parse-server. The overrides force the patched versions (patch-level, no breaking changes).

Also added: `npm install express-prom-bundle prom-client` (Prometheus metrics, see index.ts).
