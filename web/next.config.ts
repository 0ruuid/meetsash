import { readFileSync } from "node:fs";
import type { NextConfig } from "next";

// GitHub Pages serves the site from a folder, Vercel from the root of its own address.
const { VERCEL, VERCEL_PROJECT_PRODUCTION_URL } = process.env;
const base = VERCEL ? "" : "/meetsash";
const origin = VERCEL ? `https://${VERCEL_PROJECT_PRODUCTION_URL ?? "localhost"}` : "https://proxyy587.github.io";

// The app reads the same file, see scripts/package.sh.
const relay = () => { try { return readFileSync("../relay/ADDRESS", "utf8").trim(); } catch { return ""; } };
const feedback = process.env.FEEDBACK_URL ?? relay();

const config: NextConfig = {
  output: "export",
  basePath: base,
  assetPrefix: base,
  env: { NEXT_PUBLIC_BASE: base, NEXT_PUBLIC_ORIGIN: origin, NEXT_PUBLIC_FEEDBACK: feedback },
  trailingSlash: false,
  images: { unoptimized: true },
  devIndicators: false,
};

export default config;
