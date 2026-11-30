(() => {
  'use strict';

  if (!('serviceWorker' in navigator)) return;

  window.addEventListener('load', () => {
    navigator.serviceWorker.register('/service-worker.js', { scope: '/' })
      .then(registration => {
        console.info('[MS Digital Tech] PWA service worker ready:', registration.scope);
      })
      .catch(error => {
        console.error('[MS Digital Tech] PWA service worker registration failed:', error);
      });
  });

  let installPrompt = null;

  window.addEventListener('beforeinstallprompt', event => {
    event.preventDefault();
    installPrompt = event;

    if (document.getElementById('msdtInstallApp')) return;

    const button = document.createElement('button');
    button.id = 'msdtInstallApp';
    button.type = 'button';
    button.textContent = 'Install App';
    button.setAttribute('aria-label', 'Install MS Digital Tech app');
    button.style.cssText = [
      'position:fixed',
      'right:16px',
      'bottom:16px',
      'z-index:9999',
      'border:1px solid #d7b56d',
      'border-radius:999px',
      'padding:12px 18px',
      'background:#102b46',
      'color:#fff',
      'font:600 14px system-ui,sans-serif',
      'box-shadow:0 8px 24px rgba(0,0,0,.22)',
      'cursor:pointer'
    ].join(';');

    button.addEventListener('click', async () => {
      if (!installPrompt) return;
      installPrompt.prompt();
      await installPrompt.userChoice;
      installPrompt = null;
      button.remove();
    });

    document.body.appendChild(button);
  });

  window.addEventListener('appinstalled', () => {
    installPrompt = null;
    document.getElementById('msdtInstallApp')?.remove();
    console.info('[MS Digital Tech] App installed.');
  });
})();
