import { useEffect, useRef } from 'react';
import { Icon } from './Design';

// A calm, single-purpose prompt shown when a guest tries to do something that
// needs an account. Browsing stays open; this only appears on a real action.
export default function AuthPrompt({ open, reason = '', onSignIn, onCreateAccount, onClose }) {
  const dialog = useRef(null);
  const closeButton = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    const previous = document.activeElement;
    closeButton.current?.focus();
    const onKey = event => {
      if (event.key === 'Escape') {
        event.preventDefault();
        onClose();
        return;
      }
      if (event.key !== 'Tab' || !dialog.current) return;
      const focusable = [...dialog.current.querySelectorAll('button,[href],input,select,textarea,[tabindex]:not([tabindex="-1"])')].filter(
        element => !element.hasAttribute('disabled')
      );
      if (!focusable.length) return;
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    };
    document.addEventListener('keydown', onKey);
    const overflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.removeEventListener('keydown', onKey);
      document.body.style.overflow = overflow;
      if (previous instanceof HTMLElement) previous.focus();
    };
  }, [open, onClose]);

  if (!open) return null;

  return (
    <div className="account-prompt-backdrop" onMouseDown={event => { if (event.target === event.currentTarget) onClose(); }}>
      <div
        className="account-prompt"
        role="dialog"
        aria-modal="true"
        aria-labelledby="account-prompt-title"
        aria-describedby="account-prompt-body"
        ref={dialog}
      >
        <button type="button" className="account-prompt-close" aria-label="Close" onClick={onClose} ref={closeButton}>
          <Icon name="close" size={18} />
        </button>

        <span className="account-prompt-icon" aria-hidden="true"><Icon name="user" size={24} /></span>
        <span className="eyebrow">YOUR ZAMNEXUS ACCOUNT</span>
        <h2 id="account-prompt-title">Create an account to continue.</h2>
        <p id="account-prompt-body">
          You’re welcome to explore ZamNexus without an account. To {reason || 'message sellers, save listings or publish your own advertisements'}, you’ll need an account.
        </p>

        <div className="account-prompt-actions">
          <button type="button" className="primary-button" onClick={onCreateAccount}>Create Account</button>
          <button type="button" className="secondary-button" onClick={onSignIn}>Sign In</button>
        </div>
        <button type="button" className="text-button account-prompt-browse" onClick={onClose}>Continue Browsing</button>

        <p className="account-prompt-privacy">
          <Icon name="shield" size={14} /> We ask for an email address and password only. Your email is never shown on your public profile.
        </p>
      </div>
    </div>
  );
}
