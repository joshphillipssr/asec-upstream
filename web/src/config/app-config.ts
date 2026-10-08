import packageJson from "../../package.json";

const currentYear = new Date().getFullYear();

export const APP_CONFIG = {
  name: "ASEC",
  version: packageJson.version,
  copyright: `© ${currentYear}, ASEC.`,
  meta: {
    title: "ASEC — Autonomous Penetration Testing Console",
    description: "Console for the LLM-driven autonomous penetration testing system",
  },
};
