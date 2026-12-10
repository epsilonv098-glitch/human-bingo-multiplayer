import type { Config } from "tailwindcss";
export default { content: ["./src/**/*.{js,ts,jsx,tsx,mdx}"], theme: { extend: { colors: { ink: "#17211d", mint: "#b9f3d1", lime: "#d8ff72", paper: "#f6f8f5" }, boxShadow: { soft: "0 18px 60px rgba(24,44,34,.08)" } } }, plugins: [] } satisfies Config;
