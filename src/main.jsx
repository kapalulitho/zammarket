import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.jsx'
import {applyTheme} from './lib/theme'
import {backendMode} from './supabase'
import installZoomGuard from './lib/zoomGuard'
import {canonicalPath} from './lib/routes'

applyTheme()
installZoomGuard()

// Rewrite retired administration URLs before authentication sees them. This
// keeps /admin and /admin-review working for guests and refresh, not only for
// in-app navigation.
const canonical = canonicalPath(window.location.pathname)
if (canonical !== window.location.pathname) {
  window.history.replaceState({}, '', canonical + window.location.search + window.location.hash)
}

// PWA: register the service worker over HTTPS (the live site) and on
// localhost for testing. A failure must never block the app itself.
if ('serviceWorker' in navigator && (location.protocol === 'https:' || ['localhost', '127.0.0.1'].includes(location.hostname))) {
  window.addEventListener('load', () => navigator.serviceWorker.register('/sw.js').catch(() => {}));
}

createRoot(document.getElementById('root')).render(
  <StrictMode>
    {backendMode==='staging'&&<div className="staging-banner" role="status">ISOLATED STAGING · TEST ACCOUNTS ONLY · NOT PRODUCTION</div>}
    <App />
  </StrictMode>,
)
