// Technical notes for developers and testers are never part of the public
// experience. Even on the staging copy they are opt-in, so screenshots and
// demos read as the finished product. Turn them on with ?dev=1 (the choice is
// remembered for that browser) and off again with ?dev=0.
const staging = import.meta.env?.VITE_ZAMMARKET_ENV === 'staging';
const STORAGE_KEY = 'zammarket-developer-notes';

function developerNotesRequested() {
  if (typeof window === 'undefined') return false;
  try {
    const choice = new URLSearchParams(window.location.search).get('dev');
    if (choice === '1') {
      window.localStorage.setItem(STORAGE_KEY, '1');
      return true;
    }
    if (choice === '0') {
      window.localStorage.removeItem(STORAGE_KEY);
      return false;
    }
    return window.localStorage.getItem(STORAGE_KEY) === '1';
  } catch {
    return false;
  }
}

export const showDeveloperNotes = staging && developerNotesRequested();
