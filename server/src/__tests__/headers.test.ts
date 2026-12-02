import request from "supertest";
import app from "../index";

// 独立スイートとして配置することで、index.ts の import 副作用が無いことも併せて検証する
// (以前は 2 つ目のスイートが EADDRINUSE で起動できなかった)
describe("security headers", () => {
  it("sets hardening headers on API responses", async () => {
    const res = await request(app).get("/health");
    expect(res.headers["x-content-type-options"]).toBe("nosniff");
    expect(res.headers["referrer-policy"]).toBe("no-referrer");
    expect(res.headers["x-frame-options"]).toBe("SAMEORIGIN");
    expect(res.headers["cross-origin-resource-policy"]).toBe("same-site");
    expect(res.headers["x-powered-by"]).toBeUndefined();
  });
});
