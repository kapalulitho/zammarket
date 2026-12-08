import {Badge, ErrorState, Loading, Notice, Panel, SectionHeader} from './ControlUi';
import {formatMinor} from '../../lib/adminApi';
import {useAdminSection} from '../../lib/useAdminData';

const CARDS = [
  ['profiles', 'Accounts'],
  ['listings', 'Live listings'],
  ['open_reports', 'Open reports'],
  ['open_tickets', 'Open tickets'],
  ['pending_verifications', 'Pending businesses'],
  ['pending_promotions', 'Pending promotions'],
  ['pending_subscriptions', 'Pending subscriptions'],
  ['active_restrictions', 'Active restrictions'],
];

export default function OverviewSection({onNavigate, capabilities}) {
  const section = useAdminSection('overview');

  if (section.phase === 'loading' && section.rows.length === 0) return <Loading label="Reading the staging overview…" />;
  if (section.phase === 'error') return <ErrorState message={section.error} onRetry={section.reload} />;

  const data = section.rows[0] ?? {};
  const links = [
    ['users', 'Review accounts', 'users.read'],
    ['businesses', 'Verify businesses', 'businesses.read'],
    ['reports', 'Reports queue', 'reports.read'],
    ['support', 'Support inbox', 'support.read'],
    ['promotions', 'Promotion requests', 'promotions.read'],
    ['finance', 'Finance ledger', 'finance.read'],
  ].filter(([, , capability]) => capabilities.includes(capability));

  const priorities = [
    ['open_reports', 'reports', 'open reports'],
    ['open_tickets', 'support', 'open support requests'],
    ['pending_verifications', 'businesses', 'businesses awaiting verification'],
    ['pending_subscriptions', 'subscriptions', 'subscription requests'],
    ['pending_promotions', 'promotions', 'promotion requests'],
  ].map(([key, target, label]) => ({ count: Number(data[key]) || 0, target, label }))
    .filter(row => row.count > 0);

  return (
    <div>
      <SectionHeader
        title="Welcome to the Control Centre"
        description="Review, verify and moderate. Every decision is recorded in the audit log and reaches the marketplace."
      >
        <button type="button" className="cc-secondary" onClick={section.reload}>Refresh</button>
      </SectionHeader>

      {data.enforcement_enabled === false && (
        <Notice tone="info">
          Public moderation enforcement is <strong>off</strong>. Hiding a listing is recorded but does not remove it
          from public reads until the owner enables enforcement in Platform settings.
        </Notice>
      )}
      {data.finance_enabled === false && (
        <Notice tone="info">
          Finance operations are <strong>off</strong>. Ledger reads are available; credits and refunds remain blocked
          until the owner enables finance in Platform settings.
        </Notice>
      )}

      <Panel title="Needs your attention">
        {priorities.length === 0
          ? <p className="cc-muted">Nothing is waiting for review right now. New reports, support requests and verification applications appear here.</p>
          : <div className="cc-quick-links">
              {priorities.map(row => (
                <button key={row.target} type="button" className="cc-quick-link" onClick={() => onNavigate(row.target)}>
                  <strong>{row.count}</strong> {row.label}<span aria-hidden="true">→</span>
                </button>
              ))}
            </div>}
      </Panel>

      <div className="cc-cards">
        {CARDS.map(([key, label]) => (
          <article key={key}>
            <strong>{Number.isSafeInteger(Number(data[key])) ? Number(data[key]) : '—'}</strong>
            <span>{label}</span>
          </article>
        ))}
      </div>

      <div className="cc-columns">
        <Panel title="Money movement" description="Recorded in the staging ledger. No card data and no live charging.">
          <dl className="cc-facts">
            <div><dt>Credits</dt><dd>{formatMinor(data.credits_minor)}</dd></div>
            <div><dt>Refunds</dt><dd>{formatMinor(data.refunds_minor)}</dd></div>
            <div><dt>Categories version</dt><dd>{data.categories_version ?? '—'}</dd></div>
            <div><dt>Audit rows</dt><dd>{data.audit_rows ?? '—'}</dd></div>
          </dl>
        </Panel>
        <Panel title="Environment switches">
          <ul className="cc-switch-list">
            <li><span>Moderation enforcement</span><Badge tone={data.enforcement_enabled ? 'ok' : 'muted'}>{data.enforcement_enabled ? 'On' : 'Off'}</Badge></li>
            <li><span>Finance</span><Badge tone={data.finance_enabled ? 'ok' : 'muted'}>{data.finance_enabled ? 'On' : 'Off'}</Badge></li>
            <li><span>Support</span><Badge tone={data.support_enabled ? 'ok' : 'muted'}>{data.support_enabled ? 'On' : 'Off'}</Badge></li>
          </ul>
          <p className="cc-muted">Only the owner can change enforcement or finance switches.</p>
        </Panel>
      </div>

      {links.length > 0 && (
        <Panel title="Queues needing attention">
          <div className="cc-quick-links">
            {links.map(([id, label]) => (
              <button key={id} type="button" className="cc-quick-link" onClick={() => onNavigate(id)}>
                {label}<span aria-hidden="true">→</span>
              </button>
            ))}
          </div>
        </Panel>
      )}
    </div>
  );
}
