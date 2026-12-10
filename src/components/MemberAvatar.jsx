import { useEffect, useState } from 'react';
import { avatarPublicUrl, displayInitials } from '../lib/avatar';

// Small, dependency-free avatar. Missing photos, blocked images and accounts
// without a profile picture all show a calm initials badge instead of a gap.
export default function MemberAvatar({ name = '', path = '', size = 40, className = '' }) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [path]);
  const url = !failed ? avatarPublicUrl(path) : '';

  return (
    <span
      className={`member-avatar ${className}`.trim()}
      style={{ width: size, height: size, fontSize: Math.max(11, Math.round(size * 0.36)) }}
      aria-hidden="true"
    >
      {url ? <img src={url} alt="" loading="lazy" onError={() => setFailed(true)} /> : <span>{displayInitials(name)}</span>}
    </span>
  );
}
