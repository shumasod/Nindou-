/**
 * Security response headers are also set by nginx for traffic that reaches it,
 * but the frontend is not only served through nginx: the ECS task listens on
 * :3000 inside the VPC, and a change to the ingress path (or a direct hit on
 * the task) would otherwise ship a page with no headers at all. Setting them
 * here means the guarantee travels with the application rather than depending
 * on a proxy being in front of it.
 *
 * Kept deliberately aligned with infra/nginx/nginx.conf — if the two disagree,
 * the one closest to the client wins and the difference is invisible.
 */
const securityHeaders = [
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "X-Frame-Options", value: "SAMEORIGIN" },
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  {
    key: "Permissions-Policy",
    value: "camera=(), microphone=(), geolocation=(), payment=()",
  },
  {
    key: "Strict-Transport-Security",
    value: "max-age=63072000; includeSubDomains; preload",
  },
  {
    // 'unsafe-inline' is required for now: Next.js emits inline bootstrap
    // scripts and the app uses inline style objects throughout. Replacing it
    // with a nonce is a separate change.
    key: "Content-Security-Policy",
    value: [
      "default-src 'self'",
      "script-src 'self' 'unsafe-inline'",
      "style-src 'self' 'unsafe-inline'",
      "img-src 'self' data:",
      "font-src 'self' data:",
      "connect-src 'self'",
      "frame-ancestors 'none'",
      "base-uri 'self'",
      "form-action 'self'",
    ].join("; "),
  },
];

const nextConfig = {
  output: "standalone",
  experimental: {},

  // Do not advertise the framework version to every client.
  poweredByHeader: false,

  async headers() {
    return [{ source: "/:path*", headers: securityHeaders }];
  },

  async rewrites() {
    const serverUrl = process.env.SERVER_URL ?? "http://localhost:3001";
    return [
      {
        source: "/api/server/:path*",
        destination: `${serverUrl}/:path*`,
      },
    ];
  },
};

export default nextConfig;
