import { useEffect, useState } from 'react';
import { loadOwnBusinessVerification } from '../lib/businessVerification';
import { Icon } from './Design';

const LABELS = {
  verified: 'Verified business',
  pending: 'Verification under review',
  rejected: 'Verification rejected',
  unverified: 'Business not verified',
};

// Owner-facing mirror of the Control Centre decision. A badge is rendered only
// for verification_state = 'verified'; the other states are plain status text.
export default function BusinessVerificationStatus({ user }) {
  const [row, setRow] = useState(null);

  useEffect(() => {
    let active = true;

    if (!user?.id) {
      setRow(null);
      return () => {
        active = false;
      };
    }

    loadOwnBusinessVerification(user.id).then(value => {
      if (active) setRow(value);
    });

    return () => {
      active = false;
    };
  }, [user?.id]);

  if (!row?.verification_state) return null;

  const state = row.verification_state;
  const label = LABELS[state] || 'Business verification pending';

  return (
    <p className={`verification-chip ${state}`}>
      <Icon name={state === 'verified' ? 'shield' : 'check'} size={16} />
      <span>{label}</span>
      {row.name && <small>{row.name}</small>}
    </p>
  );
}
