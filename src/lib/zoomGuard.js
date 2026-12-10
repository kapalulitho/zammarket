// Keep ordinary app screens at their intended scale.
//
// CSS `touch-action: pan-x pan-y` on #root handles pinch and double-tap zoom in
// current browsers. Safari also emits its own gesture events, and a two-finger
// touchmove can still reach the page in a few older engines, so those are
// stopped here. The full-screen photo viewer is portalled to document.body and
// is explicitly exempt, so inspecting photographs keeps its zoom controls.
const ZOOMABLE = '.image-lightbox, .lightbox-stage, [data-allow-zoom]';

function allowsZoom(target) {
  return target instanceof Element && !!target.closest(ZOOMABLE);
}

function blockGesture(event) {
  if (!allowsZoom(event.target)) event.preventDefault();
}

function blockPinch(event) {
  const touches = event.touches?.length ?? 0;
  if (touches > 1 && !allowsZoom(event.target)) event.preventDefault();
}

export default function installZoomGuard() {
  if (typeof document === 'undefined') return () => {};
  // Bind to the app shell, not the whole document: the full-screen photo
  // viewer is portalled outside #root and must keep its native pinch gesture.
  const app = document.getElementById('root') || document.body;
  if (!app) return () => {};

  app.addEventListener('gesturestart', blockGesture, { passive: false });
  app.addEventListener('gesturechange', blockGesture, { passive: false });
  app.addEventListener('gestureend', blockGesture, { passive: false });
  app.addEventListener('touchmove', blockPinch, { passive: false });

  return () => {
    app.removeEventListener('gesturestart', blockGesture);
    app.removeEventListener('gesturechange', blockGesture);
    app.removeEventListener('gestureend', blockGesture);
    app.removeEventListener('touchmove', blockPinch);
  };
}
