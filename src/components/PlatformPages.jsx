import { Icon } from './Design';
import { moreSections } from '../lib/categoryInfo';

// The More page is a compact launcher: recognisable icons and short names, not
// paragraphs. Guests can open every browsing destination; account tools invite
// them to sign in only when they choose one.
export function ServicesDirectory({ onNavigate, onLogin, user }) {
  function open(item) {
    if (item.needsAccount && !user) {
      onLogin?.({
        action: item.page === 'Post' ? 'publish' : 'manage',
        page: item.page,
        label: item.page === 'Post' ? 'publish a listing' : `open ${item.label.toLowerCase()}`,
      });
      return;
    }
    onNavigate(item.page);
  }

  return (
    <section className="platform-page more-hub">
      <header className="more-hero">
        <span className="eyebrow">EVERYTHING IN ONE PLACE</span>
        <h1>More of ZamNexus.</h1>
      </header>

      {moreSections.map(group => (
        <section className="more-group" key={group.title}>
          <h2 className="more-group-title">{group.title}</h2>
          <div className="more-icon-grid">
            {group.items.map(item => (
              <button
                type="button"
                className="more-icon-card"
                key={`${group.title}-${item.page}`}
                onClick={() => open(item)}
                aria-label={`Open ${item.label}`}
              >
                <span className="more-icon" aria-hidden="true"><Icon name={item.icon} size={24} /></span>
                <span className="more-icon-label">{item.label}</span>
              </button>
            ))}
          </div>
        </section>
      ))}
    </section>
  );
}

export const MoreHub = ServicesDirectory;
