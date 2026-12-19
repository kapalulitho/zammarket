import {useEffect, useState} from 'react';
import {
  Badge, DataTable, ErrorState, Loading, Notice, Pager, Panel,
  SectionHeader, Toolbar,
} from './ControlUi';
import {
  adminAuditExport, auditExportFilename, formatDate, formatMinor,
  friendlyAdminError, settingsPatch,
} from '../../lib/adminApi';
import {useAdminAction, useAdminSection} from '../../lib/useAdminData';

// ---------------------------------------------------------------------------
// Platform settings
// ---------------------------------------------------------------------------
export function SettingsSection({capabilities, sessionRole}) {
  const section = useAdminSection('settings');
  const action = useAdminAction(() => section.reload());
  const [form, setForm] = useState(null);
  const [validation, setValidation] = useState('');
  const [reason, setReason] = useState('');
  const isOwner = sessionRole === 'owner';
  const canWrite = capabilities.includes('settings.write');
  const data = section.rows[0];

  useEffect(() => {
    if (!data) return;
    // oxlint-disable-next-line react/set-state-in-effect
    setForm({
      enforcement_enabled: data.enforcement_enabled,
      promotions_enabled: data.promotions_enabled,
      support_enabled: data.support_enabled,
      finance_enabled: data.finance_enabled,
      low_risk_limit: (Number(data.low_risk_limit_minor) / 100).toFixed(2),
      export_row_limit: String(data.export_row_limit),
    });
  }, [data]);

  if (section.phase === 'loading' && !data) return <Loading />;
  if (section.phase === 'error') return <ErrorState message={section.error} onRetry={section.reload} />;
  if (!data || !form) return <ErrorState message="Settings could not be read." onRetry={section.reload} />;

  function set(key, value) {
    setForm(current => ({...current, [key]: value}));
  }

  async function save() {
    setValidation('');
    let patch;
    try {
      patch = settingsPatch({form, revision: data.revision, isOwner, reason});
    } catch (error) {
      setValidation(error.message);
      return;
    }
    const result = await action.run('settings.update', patch);
    if (result) setReason('');
  }

  return (
    <div>
      <SectionHeader title="Platform settings" description="Versioned platform switches. Sensitive switches are owner-only and every change is audited." />
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}

      <div className="cc-columns">
        <Panel title="Operations">
          <div className="cc-form">
            {[
              ['support_enabled', 'Support operations', 'Replies, status changes and case excerpts.'],
              ['promotions_enabled', 'Promotion review', 'Approve or reject promotion requests.'],
              ['enforcement_enabled', 'Public moderation enforcement', 'Hide moderated listings from public reads. Owner only.'],
              ['finance_enabled', 'Finance operations', 'Credits, refunds and subscription decisions. Owner only.'],
            ].map(([key, label, hint]) => (
              <label key={key} className="cc-check">
                <input
                  type="checkbox"
                  checked={Boolean(form[key])}
                  disabled={!canWrite || ((key === 'enforcement_enabled' || key === 'finance_enabled') && !isOwner)}
                  onChange={event => set(key, event.target.checked)}
                />
                <span>
                  <strong>{label}</strong>
                  <small className="cc-muted">{hint}</small>
                </span>
              </label>
            ))}
            <label>
              <span>Low-risk limit (major units)</span>
              <input type="text" value={form.low_risk_limit} disabled={!canWrite || !isOwner} onChange={event => set('low_risk_limit', event.target.value)} />
              <small className="cc-muted">
                Owner only. Amounts above this require the owner. Currently {formatMinor(data.low_risk_limit_minor)}.
              </small>
            </label>
            <label>
              <span>Audit export row limit</span>
              <input type="number" min="1" max="20000" value={form.export_row_limit} disabled={!canWrite} onChange={event => set('export_row_limit', event.target.value)} />
            </label>
            <label>
              <span>Reason for this change</span>
              <textarea rows="3" maxLength="500" value={reason} onChange={event => setReason(event.target.value)} />
            </label>
            {validation && <p className="cc-inline-error" role="alert">{validation}</p>}
            {canWrite && (
              <button type="button" className="cc-primary" disabled={action.busy} onClick={save}>
                {action.busy ? 'Saving…' : 'Save settings'}
              </button>
            )}
          </div>
        </Panel>

        <Panel title="Current state" description={`Revision ${data.revision}. Categories version ${data.categories_version}.`}>
          <dl className="cc-facts">
            <div><dt>Moderation enforcement</dt><dd><Badge tone={data.enforcement_enabled ? 'danger' : 'muted'}>{data.enforcement_enabled ? 'On' : 'Off'}</Badge></dd></div>
            <div><dt>Finance</dt><dd><Badge tone={data.finance_enabled ? 'ok' : 'muted'}>{data.finance_enabled ? 'On' : 'Off'}</Badge></dd></div>
            <div><dt>Support</dt><dd><Badge tone={data.support_enabled ? 'ok' : 'muted'}>{data.support_enabled ? 'On' : 'Off'}</Badge></dd></div>
            <div><dt>Promotions</dt><dd><Badge tone={data.promotions_enabled ? 'ok' : 'muted'}>{data.promotions_enabled ? 'On' : 'Off'}</Badge></dd></div>
            <div><dt>Last updated</dt><dd>{formatDate(data.updated_at)}</dd></div>
            <div><dt>Updated by</dt><dd>{data.updated_by || '—'}</dd></div>
          </dl>
          <p className="cc-muted">Enforcement defaults off. Turning it on changes public listing visibility immediately; verify the queue before enabling it. Enforcement, finance and the low-risk limit are owner-only.</p>
        </Panel>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Audit log
// ---------------------------------------------------------------------------
export function AuditSection({capabilities}) {
  const section = useAdminSection('audit');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [notice, setNotice] = useState('');
  const canExport = capabilities.includes('audit.export');

  async function exportRows() {
    setBusy(true);
    setError('');
    setNotice('');
    try {
      const rows = await adminAuditExport({fromDays: 30, limit: 5000});
      const blob = new Blob([JSON.stringify(rows, null, 2)], {type: 'application/json'});
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = auditExportFilename();
      link.click();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
      setNotice(`Exported ${rows.length} audit rows. The export itself was audited.`);
    } catch (failure) {
      setError(friendlyAdminError(failure));
    } finally {
      setBusy(false);
    }
  }

  const columns = [
    {key: 'created_at', label: 'Time', render: row => formatDate(row.created_at)},
    {key: 'actor', label: 'Actor', render: row => (
      <div className="cc-entity"><strong>{row.actor_role || 'system'}</strong><small>{row.actor_id || '—'}</small></div>
    )},
    {key: 'action', label: 'Action', render: row => <Badge tone="muted">{row.action}</Badge>},
    {key: 'capability', label: 'Capability', render: row => row.capability || '—'},
    {key: 'target', label: 'Target', render: row => row.target_id ? `${row.target_kind || 'record'} · ${row.target_id}` : (row.target_kind || '—')},
    {key: 'summary', label: 'Summary', render: row => row.summary},
  ];

  return (
    <div>
      <SectionHeader title="Security & audit" description="Append-only administrative history. Rows cannot be updated or deleted by any role.">
        {canExport && <button type="button" className="cc-secondary" disabled={busy} onClick={exportRows}>{busy ? 'Exporting…' : 'Export 30 days'}</button>}
      </SectionHeader>
      {notice && <Notice tone="ok" onDismiss={() => setNotice('')}>{notice}</Notice>}
      {error && <Notice tone="danger" onDismiss={() => setError('')}>{error}</Notice>}
      {!canExport && <Notice tone="info">Your role can read the audit log but not export it.</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search action, summary or actor UUID" />
        {section.phase === 'loading' && section.rows.length === 0 ? <Loading /> : section.phase === 'error' ? (
          <ErrorState message={section.error} onRetry={section.reload} />
        ) : (
          <>
            <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No audit rows match this search." />
            <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
          </>
        )}
      </Panel>
    </div>
  );
}
