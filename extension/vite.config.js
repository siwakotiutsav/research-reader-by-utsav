import { copyFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';
import { defineConfig } from 'vite';

export default defineConfig({
  base: './',
  plugins: [
    {
      name: 'copy-mv3-assets',
      apply: 'build',
      closeBundle() {
        for (const f of ['manifest.json', 'manifest.firefox.json', 'background.js']) {
          if (existsSync(f)) copyFileSync(f, resolve('dist', f));
        }
        const pngSrc = resolve('../assets/branding/app_icon.png');
        if (existsSync(pngSrc)) copyFileSync(pngSrc, resolve('dist', 'icon.png'));
        const iconSrc = resolve('../web/public/icon.svg');
        if (existsSync(iconSrc)) copyFileSync(iconSrc, resolve('dist', 'icon.svg'));
      },
    },
  ],
  build: {
    outDir: 'dist',
    target: 'es2022',
    rollupOptions: {
      input: {
        sidepanel: resolve('sidepanel.html'),
      },
    },
  },
  worker: {
    format: 'es',
  },
  optimizeDeps: {
    exclude: ['kokoro-js'],
  },
});
