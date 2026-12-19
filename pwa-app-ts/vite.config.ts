import { tiliaQuery } from "@tilia/query/vite";
import { defineConfig } from "vite";
import { server } from "./server.ts";

const manifest = {
  name: "Cards",
  short_name: "Cards",
  theme_color: "#2b6b4f",
  background_color: "#ffffff",
  icons: [{ src: "icon.svg", sizes: "any", type: "image/svg+xml" }],
};

// `vite build` makes a normal app, and `vite build --mode pwa` a PWA.
export default defineConfig(({ mode }) => ({
  plugins: [
    server(),
    tiliaQuery({ setup: "./src/setup.ts", name: "cards", pwa: mode === "pwa", manifest }),
  ],
}));
