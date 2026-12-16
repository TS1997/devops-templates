import inertia from '@inertiajs/vite';
import tailwindcss from '@tailwindcss/vite';
import react from '@vitejs/plugin-react';
import laravel from 'laravel-vite-plugin';
import { defineConfig } from 'vite';

export default defineConfig({
  plugins: [
    laravel({
      input: ['resources/css/app.css', 'resources/js/app.tsx'],
      refresh: true,
    }),
    inertia(),
    react({
      babel: {
        plugins: ['babel-plugin-react-compiler'],
      },
    }),
    tailwindcss(),
  ],
  // Maps without the sourceMappingURL comment: read by the server's Faro receiver, not served.
  build: {
    sourcemap: 'hidden',
  },
  server: {
    watch: {
      ignored: [
        '**/.devenv/**',
        '**/.direnv/**',
        '**/node_modules/**',
        '**/storage/**',
        '**/bootstrap/cache/**',
        '**/public/build/**',
        '**/vendor/**',
      ],
    },
  },
});
