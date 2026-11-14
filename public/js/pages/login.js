import { exchangeSession } from '../api.js';
import { go } from '../router.js';
import { esc } from '../layout.js';

// Only follow ?redirect= back to this app or to a flow subdomain.
function safeRedirect(raw) {
  if (!raw) return null;
  try {
    const url = new URL(raw, window.location.origin);
    if (url.origin === window.location.origin) return url.href;
    if (url.protocol === 'https:' && /^[a-z0-9]([a-z0-9-]*[a-z0-9])?\.etl\.cnxkit\.com$/.test(url.hostname)) {
      return url.href;
    }
  } catch (_) { /* ignore malformed redirect */ }
  return null;
}

export async function mount(container) {
  const redirect = safeRedirect(new URLSearchParams(window.location.search).get('redirect'));
  const ssoHref  = redirect ? `/auth/sso?redirect=${encodeURIComponent(redirect)}` : '/auth/sso';

  container.innerHTML = `
    <div class="login-page">
      <div class="login-card">
        <h1 class="login-title">⚙ ETL Flow Editor</h1>
        <p class="login-subtitle">Sign in to manage your ETL flows</p>
        <div id="login-error" class="alert alert-error hidden" style="margin-bottom:1rem"></div>
        <a class="btn btn-primary btn-full" id="sso-btn" href="${esc(ssoHref)}">Sign in with SSO</a>
      </div>
    </div>
  `;

  // Back from sso (or still signed in): trade the session cookie for a token.
  try {
    const session = await exchangeSession();
    if (!session) return;
    if (redirect) {
      window.location.href = redirect;
    } else {
      go('/flows');
    }
  } catch (err) {
    const errorEl = container.querySelector('#login-error');
    errorEl.textContent = err.message || 'Could not check your sign-in.';
    errorEl.classList.remove('hidden');
  }
}
