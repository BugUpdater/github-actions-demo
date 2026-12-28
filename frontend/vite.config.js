import { defineConfig } from 'vite'

// 本地开发把 /api 代理到本机后端；生产环境由 nginx 同域反代，前端只用相对路径
export default defineConfig({
  server: {
    port: 5173,
    proxy: {
      '/api': 'http://127.0.0.1:8000',
      '/healthz': 'http://127.0.0.1:8000',
    },
  },
  build: {
    outDir: 'dist',
  },
})
