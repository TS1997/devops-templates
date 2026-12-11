const { stripVTControlCharacters } = require("node:util");

const writeError = console.error.bind(console);
console.error = (...args) => {
  if (args.length === 1 && typeof args[0] === "string") {
    const message = stripVTControlCharacters(args[0]);
    if (/^\s*SSR ERROR(?:[ \t]|\r?\n)/.test(message)) {
      return writeError(
        JSON.stringify({ level: "error", message, event: "inertia.ssr.error" }),
      );
    }
  }
  return writeError(...args);
};
