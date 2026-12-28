// 页面只做一件事：请求后端 /api/hello，把返回的 message 显示出来。
// 接口用相对路径，本地由 vite 代理，生产由 nginx 同域反代，避免跨域配置。

import './style.css'

const resultEl = document.querySelector('#result')
const refreshBtn = document.querySelector('#refresh')
const buildEl = document.querySelector('#build')

// 构建时由 CI 注入版本号（VITE_BUILD_VERSION），页面上能直接看到线上跑的是哪一版
buildEl.textContent = import.meta.env.VITE_BUILD_VERSION || 'dev'

function render(html, className) {
  resultEl.innerHTML = `<span class="${className}">${html}</span>`
}

async function load() {
  render('加载中...', 'status')
  refreshBtn.disabled = true

  try {
    const response = await fetch('/api/hello')
    if (!response.ok) {
      throw new Error(`HTTP ${response.status}`)
    }
    const data = await response.json()
    render(data.message, 'message')
  } catch (error) {
    render(`请求失败：${error.message}`, 'error')
  } finally {
    refreshBtn.disabled = false
  }
}

refreshBtn.addEventListener('click', load)
load()
