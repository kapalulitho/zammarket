import {showDeveloperNotes} from '../lib/devNotes';

// Customer-facing pages explain their own limits in their own copy. The internal
// "preview mode" panel is for developers and testers only, so it is not rendered
// on the public experience. When notes are on, keep the honest status panel.
export default function ExpansionNotice({capability, name}) {
  if (!showDeveloperNotes) return null;
  return capability.ready
    ? <p className="muted">Publishing is open here.</p>
    : <div className="setup-notice" role="status">
        <strong>{capability.loading ? 'Checking what’s available…' : `${name}: preview mode`}</strong>
        <p>{capability.error || 'You can build a private preview, but publishing and saving open later. Previews are only for you and clear when you leave this page.'}</p>
        <button className="text-button" onClick={capability.retry}>Check again</button>
      </div>;
}
