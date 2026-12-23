{{flutter_js}}
{{flutter_build_config}}

(() => {
  const serviceWorker = navigator.serviceWorker;
  if (!serviceWorker) {
    _flutter.loader.load();
    return;
  }

  const workerUrl = new URL(
    'flutter_service_worker.js?v=' + {{flutter_service_worker_version}},
    document.baseURI,
  ).href;
  const currentWorker = serviceWorker.controller;
  let registration;
  const register = () => registration ??= serviceWorker.register(workerUrl);

  const prepareOffline = async () => {
    try {
      const { installing, waiting, active } = await register();
      const worker = installing || waiting || active;
      if (!worker) return;
      const warmStartupCache = () => worker.postMessage({
        type: 'cache-startup-resources',
        urls: performance.getEntriesByType('resource').map((entry) => entry.name),
      });
      if (worker.state === 'activated') {
        warmStartupCache();
      } else {
        worker.addEventListener('statechange', () => {
          if (worker.state === 'activated') warmStartupCache();
        });
      }
    } catch (error) {
      console.warn('CrispOffice could not enable offline storage.', error);
    }
  };
  window.addEventListener('flutter-first-frame', prepareOffline, { once: true });

  // On an upgrade, let the new worker take over before it can serve cached
  // application code from a different build. A cold visit starts immediately.
  if (currentWorker && currentWorker.scriptURL !== workerUrl) {
    let checkController;
    const updated = new Promise((resolve) => {
      checkController = () => {
        if (serviceWorker.controller?.scriptURL === workerUrl) resolve();
      };
      serviceWorker.addEventListener('controllerchange', checkController);
      register().then(checkController, resolve);
    });
    let timeout;
    const fallback = new Promise((resolve) => { timeout = setTimeout(resolve, 2000); });
    Promise.race([updated, fallback]).then(() => {
      clearTimeout(timeout);
      serviceWorker.removeEventListener('controllerchange', checkController);
      _flutter.loader.load();
    });
  } else {
    _flutter.loader.load();
  }
})();
