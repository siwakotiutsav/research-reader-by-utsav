import { readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { defineConfig } from 'vite';

export default defineConfig({
  base: './',
  plugins: [{
    name: 'offline-reader',
    apply: 'build',
    closeBundle() {
      const paths = readdirSync('dist/assets').sort().map(file => './assets/'+file);
      const worker = readFileSync('public/sw.js','utf8');
      const id = createHash('sha256').update(worker).update(readFileSync('dist/index.html')).update(JSON.stringify(paths)).digest('hex').slice(0,16);
      writeFileSync('dist/sw.js', worker.replace('/* precache */ []',JSON.stringify(paths)).replace('BUILD_ID',id));
    },
  }],
  build: {
    outDir: 'dist',
    target: 'es2022',
  },
  worker: {
    format: 'es',
  },
  optimizeDeps: {
    exclude: ['kokoro-js'],
  },
});
