import {useState} from 'react';
import {
  ActionDialog, Badge, DataTable, ErrorState, Loading, Notice, Pager,
  Panel, SectionHeader, Toolbar,
} from './ControlUi';
import {REASON_FIELD} from './fields';
import {formatDate, slugify, statusTone} from '../../lib/adminApi';
import {useAdminAction, useAdminSection} from '../../lib/useAdminData';

function SectionState({section, children}) {
  if (section.phase === 'loading' && section.rows.length === 0) return <Loading />;
  if (section.phase === 'error') return <ErrorState message={section.error} onRetry={section.reload} />;
  return children;
}

// ---------------------------------------------------------------------------
// Listings
// ---------------------------------------------------------------------------
export function ListingsSection({capabilities, enforcementEnabled}) {
  const section = useAdminSection('listings');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const canModerate = capabilities.includes('listings.moderate');

  const columns = [
    {key: 'title', label: 'Listing', render: row => (
      <div className="cc-entity"><strong>{row.title || 'Untitled listing'}</strong><small>{row.id}</small></div>
    )},
    {key: 'status', label: 'Status', render: row => <Badge tone={row.deleted ? 'danger' : statusTone(row.status)}>{row.deleted ? 'deleted' : row.status || '—'}</Badge>},
    {key: 'category', label: 'Category', render: row => row.category || '—'},
    {key: 'location', label: 'Location', render: row => row.location || '—'},
    {key: 'moderation', label: 'Moderation', render: row => (
      <Badge tone={row.hidden ? 'danger' : 'ok'}>{row.hidden ? 'Hidden' : 'Visible'}</Badge>
    )},
    {key: 'created', label: 'Created', render: row => formatDate(row.created_at)},
    {key: 'actions', label: '', render: row => canModerate ? (
      <div className="cc-row-actions">
        {row.hidden ? (
          <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'listings.restore', row}); }}>Restore</button>
        ) : (
          <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'listings.hide', row}); }}>Hide</button>
        )}
      </div>
    ) : null},
  ];

  return (
    <div>
      <SectionHeader title="Listings & services" description="Hide or restore a listing with a recorded reason. Public suppression applies only while enforcement is on." />
      {!enforcementEnabled && (
        <Notice tone="info">Enforcement is off. Moderation decisions are recorded and visible here but do not change public listing reads.</Notice>
      )}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search title, category or location" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No listings match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'listings.hide' ? 'Hide listing' : 'Restore listing'}
        description={`${dialog?.row?.title || dialog?.row?.id || ''}. Moderation revision ${dialog?.row?.moderation_revision ?? 0}.`}
        fields={[REASON_FIELD]}
        submitLabel={dialog?.mode === 'listings.hide' ? 'Hide listing' : 'Restore listing'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={values => action.run(dialog.mode, {
          listing_id: dialog.row.id,
          revision: Number(dialog.row.moderation_revision ?? 0),
          reason: values.reason,
        })}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Categories
// ---------------------------------------------------------------------------
export function CategoriesSection({capabilities}) {
  const section = useAdminSection('categories');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const canWrite = capabilities.includes('categories.write');

  const fields = [
    {name: 'label', label: 'Label', required: true, value: dialog?.row?.label, placeholder: 'Home & Garden'},
    {name: 'slug', label: 'Slug', required: true, value: dialog?.row?.slug, placeholder: 'home-garden', hint: 'Lowercase letters, numbers and dashes.'},
    {name: 'group_label', label: 'Group', value: dialog?.row?.group_label ?? 'Marketplace', placeholder: 'Marketplace'},
    {name: 'position', label: 'Position', type: 'number', min: 0, max: 100000, value: dialog?.row?.position ?? 100},
    REASON_FIELD,
  ];

  const columns = [
    {key: 'label', label: 'Category', render: row => (
      <div className="cc-entity"><strong>{row.label}</strong><small>{row.slug}</small></div>
    )},
    {key: 'group_label', label: 'Group'},
    {key: 'position', label: 'Position'},
    {key: 'active', label: 'State', render: row => <Badge tone={row.active ? 'ok' : 'danger'}>{row.active ? 'Active' : 'Archived'}</Badge>},
    {key: 'revision', label: 'Revision'},
    {key: 'updated_at', label: 'Updated', render: row => formatDate(row.updated_at)},
    {key: 'actions', label: '', render: row => canWrite ? (
      <div className="cc-row-actions">
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'edit', row}); }}>Edit</button>
        {row.active && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'archive', row}); }}>Archive</button>}
      </div>
    ) : null},
  ];

  async function submit(values) {
    if (dialog.mode === 'archive') {
      return action.run('categories.archive', {id: dialog.row.id, revision: Number(dialog.row.revision)});
    }
    const slug = slugify(values.slug || values.label);
    if (!slug) return null;
    return action.run('categories.upsert', {
      id: dialog.row?.id ?? null,
      slug,
      label: values.label,
      group_label: values.group_label,
      position: Number(values.position || 100),
      revision: dialog.row ? Number(dialog.row.revision) : null,
    });
  }

  return (
    <div>
      <SectionHeader title="Categories" description="Staging taxonomy. Publishing to the public app is a later, explicit step; the public catalogue keeps its static fallback.">
        {canWrite && <button type="button" className="cc-primary" onClick={() => { action.clear(); setDialog({mode: 'new'}); }}>New category</button>}
      </SectionHeader>
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search category or slug" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No categories found." />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'archive' ? 'Archive category' : dialog?.mode === 'edit' ? 'Edit category' : 'New category'}
        fields={fields}
        submitLabel={dialog?.mode === 'archive' ? 'Archive' : 'Save category'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={submit}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Reports
// ---------------------------------------------------------------------------
export function ReportsSection({capabilities}) {
  const section = useAdminSection('reports');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const canResolve = capabilities.includes('reports.resolve');

  const columns = [
    {key: 'target', label: 'Report', render: row => (
      <div className="cc-entity">
        <strong>{row.reason}</strong>
        <small>{row.target_kind} · {row.target_id}</small>
        {row.details && <small className="cc-clamp">{row.details}</small>}
      </div>
    )},
    {key: 'state', label: 'State', render: row => <Badge tone={statusTone(row.state)}>{row.state}</Badge>},
    {key: 'priority', label: 'Priority', render: row => <Badge tone={row.priority === 'high' ? 'danger' : row.priority === 'low' ? 'muted' : 'warn'}>{row.priority}</Badge>},
    {key: 'created_at', label: 'Reported', render: row => formatDate(row.created_at)},
    {key: 'assigned_to', label: 'Assigned', render: row => row.assigned_to ? 'Claimed' : 'Unclaimed'},
    {key: 'actions', label: '', render: row => canResolve && ['open', 'reviewing'].includes(row.state) ? (
      <div className="cc-row-actions">
        {!row.assigned_to && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'reports.claim', row}); }}>Claim</button>}
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'reports.resolve', row}); }}>Resolve</button>
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'reports.dismiss', row}); }}>Dismiss</button>
      </div>
    ) : null},
  ];

  return (
    <div>
      <SectionHeader title="Reports & disputes" description="Every decision records a reason, increments the report revision and writes an audit row." />
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search reason, target or detail" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No reports match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'reports.claim' ? 'Claim report'
          : dialog?.mode === 'reports.resolve' ? 'Resolve report' : 'Dismiss report'}
        description={`Revision ${dialog?.row?.revision ?? '—'}.`}
        fields={[dialog?.mode === 'reports.claim'
          ? {name: 'reason', label: 'Handling note', type: 'textarea', required: true, rows: 3, maxLength: 1000}
          : REASON_FIELD]}
        submitLabel={dialog?.mode === 'reports.claim' ? 'Claim' : dialog?.mode === 'reports.resolve' ? 'Resolve' : 'Dismiss'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={values => action.run(dialog.mode, {
          report_id: dialog.row.id,
          revision: Number(dialog.row.revision),
          reason: values.reason,
        })}
      />
    </div>
  );
}
