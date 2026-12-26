import { resolve } from 'node:path';
import { defineConfig } from 'vite';

export default defineConfig({
  build: {
    lib: {
      entry: resolve(__dirname, 'src/app.ts'),
      name: 'TaktDuoViewer',
      formats: ['iife'],
      fileName: () => 'duo-viewer.js',
    },
    outDir: resolve(__dirname, '../../WebHostingTemplate'),
    emptyOutDir: false,
    sourcemap: false,
    minify: true,
  },
});
