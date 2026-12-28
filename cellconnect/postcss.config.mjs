// Utilisé seulement par la compilation Webpack (npm run build:webpack, ex. Hostinger) :
// Turbopack traite déjà Tailwind via la règle définie dans next.config.ts.
const config = { plugins: process.env.CC_WEBPACK === "1" ? { "@tailwindcss/postcss": {} } : {} };
export default config;
