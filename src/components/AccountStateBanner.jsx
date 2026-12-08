import { useEffect, useState } from 'react';
import { loadAccountState } from '../lib/accountState';
import { Icon } from './Design';

const formatExpiry = value => {
  if (!value) return '';
  const date = new Date(value);
  if (!Number.isFinite(date.getTime())) return '';
  return new Intl.DateTimeFormat('en-ZM', {
    day: 'numeric',
    month: 'long',
    year: 'numeric',
  }).format(date);
};

// Shown only when the server says this account is restricted or suspended.
// The reason and appeal text come from the restriction record, not from the UI.
export default function AccountStateBanner({ user, onNavigate }) {
  const [state, setState] = useState(null);

  useEffect(() => {
    let active = true;

    if (!user?.id) {
      setState(null);
      return () => {
        active = false;
      };
    }

    loadAccountState(user.id).then(value => {
      if (active) setState(value);
    });

    return () => {
      active = false;
    };
  }, [user?.id]);

  if (!state?.restricted) return null;

  const suspended = state.kind === 'suspension';
  const expiry = formatExpiry(state.expires_at);

  return (
    <section className="account-state-banner" role="alert" aria-live="polite">
      <div>
        <strong>
          <Icon name="shield" size={17} />{' '}
          {suspended ? 'Your account is suspended' : 'Your account is restricted'}
        </strong>
        <p>{state.reason}</p>
        {expiry && <p>This restriction is scheduled to end on {expiry}.</p>}
        <p>{state.appeal}</p>
      </div>
      <button
        type="button"
        className="secondary-button"
        onClick={() => onNavigate?.('Safety')}
      >
        Open support
      </button>
    </section>
  );
}
