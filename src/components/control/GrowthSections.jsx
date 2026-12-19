import {useState} from 'react';
import {
  ActionDialog, Badge, DataTable, ErrorState, Loading, Notice, Pager,
  Panel, SectionHeader, Toolbar,
} from './ControlUi';
import {REASON_FIELD} from './fields';
import {
  formatDate, formatMinor, newIdempotencyKey, parseAmountToMinor, statusTone,
} from '../../lib/adminApi';
import {useAdminAction, useAdminSection} from '../../lib/useAdminData';

function SectionState({section, children}) {
  if (section.phase === 'loading' && section.rows.length === 0) return <Loading />;
  if (section.phase === 'error') return <ErrorState message={section.error} onRetry={section.reload} />;
  return children;
}

// ---------------------------------------------------------------------------
// Promotions
// ---------------------------------------------------------------------------
export function PromotionsSection({capabilities, promotionsEnabled}) {
  const section = useAdminSection('promotions');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const canReview = capabilities.includes('promotions.review');

  const columns = [
    {key: 'title', label: 'Request', render: row => (
      <div className="cc-entity"><strong>{row.title}</strong><small>{row.target_kind} · {row.target_id || '—'}</small></div>
    )},
    {key: 'budget', label: 'Budget', render: row => formatMinor(row.budget_minor)},
    {key: 'state', label: 'State', render: row => <Badge tone={statusTone(row.state)}>{row.state}</Badge>},
    {key: 'note', label: 'Decision note', render: row => row.note || '—'},
    {key: 'created_at', label: 'Requested', render: row => formatDate(row.created_at)},
    {key: 'actions', label: '', render: row => canReview && row.state === 'pending' ? (
      <div className="cc-row-actions">
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'promotions.approve', row}); }}>Approve</button>
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'promotions.reject', row}); }}>Reject</button>
      </div>
    ) : null},
  ];

  return (
    <div>
      <SectionHeader title="Advertising & promotions" description="Sponsorship is explicit. Nothing here creates a live paid placement or charges a card." />
      {!promotionsEnabled && <Notice tone="danger">Promotion review is disabled in Platform settings.</Notice>}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search title or state" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No promotion requests match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'promotions.approve' ? 'Approve promotion' : 'Reject promotion'}
        description={`${dialog?.row?.title || ''}. Revision ${dialog?.row?.revision ?? '—'}.`}
        fields={[REASON_FIELD]}
        submitLabel={dialog?.mode === 'promotions.approve' ? 'Approve' : 'Reject'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={values => action.run(dialog.mode, {
          promotion_id: dialog.row.id,
          revision: Number(dialog.row.revision),
          reason: values.reason,
        })}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Finance ledger
// ---------------------------------------------------------------------------
export function FinanceSection({capabilities, financeEnabled}) {
  const section = useAdminSection('finance');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const [validation, setValidation] = useState('');
  const canManage = capabilities.includes('finance.manage');

  const columns = [
    {key: 'user', label: 'Account', render: row => (
      <div className="cc-entity"><strong>{row.user_masked || 'Account'}</strong><small>{row.user_id}</small></div>
    )},
    {key: 'kind', label: 'Kind', render: row => <Badge tone={row.kind === 'refund' ? 'danger' : 'ok'}>{row.kind}</Badge>},
    {key: 'amount', label: 'Amount', render: row => formatMinor(row.amount_minor, row.currency)},
    {key: 'reason', label: 'Reason', render: row => row.reason},
    {key: 'reference', label: 'Reference', render: row => row.reference || '—'},
    {key: 'created_at', label: 'Recorded', render: row => formatDate(row.created_at)},
  ];

  async function submit(values) {
    setValidation('');
    let amountMinor;
    try {
      amountMinor = parseAmountToMinor(values.amount);
    } catch (error) {
      setValidation(error.message);
      return null;
    }
    return action.run(dialog.mode, {
      user_id: values.user_id.trim(),
      amount_minor: amountMinor,
      currency: values.currency || 'ZMW',
      reference: values.reference || null,
      reason: values.reason,
      idempotency_key: newIdempotencyKey(),
    });
  }

  return (
    <div>
      <SectionHeader title="Finance ledger" description="Internal ledger records only. No card data, no provider calls and no live charging. Amounts above the low-risk limit require the owner.">
        {canManage && <button type="button" className="cc-primary" onClick={() => { action.clear(); setValidation(''); setDialog({mode: 'finance.credit'}); }}>Record credit</button>}
        {canManage && <button type="button" className="cc-secondary" onClick={() => { action.clear(); setValidation(''); setDialog({mode: 'finance.refund'}); }}>Record refund</button>}
      </SectionHeader>
      {!financeEnabled && <Notice tone="danger">Finance operations are disabled in Platform settings. Reads remain available; writes are blocked.</Notice>}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search reason, kind or reference" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No ledger entries match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'finance.refund' ? 'Record refund' : 'Record credit'}
        description="The entry is idempotent and cannot be edited or deleted. It does not move real money."
        fields={[
          {name: 'user_id', label: 'Account UUID', required: true},
          {name: 'amount', label: 'Amount (major units)', required: true, placeholder: '250.00', hint: 'Converted to minor units by the client and validated again by the server.'},
          {name: 'currency', label: 'Currency', value: 'ZMW', maxLength: 3},
          {name: 'reference', label: 'Reference (optional)'},
          REASON_FIELD,
        ]}
        submitLabel={dialog?.mode === 'finance.refund' ? 'Record refund' : 'Record credit'}
        busy={action.busy}
        error={action.error || validation}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={submit}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Subscriptions
// ---------------------------------------------------------------------------
export function SubscriptionsSection({capabilities, financeEnabled}) {
  const section = useAdminSection('subscriptions');
  const action = useAdminAction(() => section.reload());
  const [dialog, setDialog] = useState(null);
  const canManage = capabilities.includes('finance.manage');

  const columns = [
    {key: 'plan', label: 'Plan', render: row => (
      <div className="cc-entity"><strong>{row.plan_label || row.plan_code}</strong><small>{formatMinor(row.monthly_minor)} / month</small></div>
    )},
    {key: 'owner', label: 'Account', render: row => row.owner_id},
    {key: 'state', label: 'State', render: row => <Badge tone={statusTone(row.state)}>{row.state}</Badge>},
    {key: 'note', label: 'Note', render: row => row.note || '—'},
    {key: 'created_at', label: 'Requested', render: row => formatDate(row.created_at)},
    {key: 'actions', label: '', render: row => canManage && row.state === 'pending' ? (
      <div className="cc-row-actions">
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'subscriptions.approve', row}); }}>Approve</button>
        <button type="button" className="cc-secondary" onClick={() => { action.clear(); setDialog({mode: 'subscriptions.reject', row}); }}>Reject</button>
      </div>
    ) : null},
  ];

  return (
    <div>
      <SectionHeader title="Subscriptions" description="Plan requests are reviewed here. Approval records a decision; it does not begin billing or charging." />
      {!financeEnabled && <Notice tone="danger">Finance operations are disabled in Platform settings. Decisions are blocked.</Notice>}
      {action.notice && <Notice tone="ok" onDismiss={action.clear}>{action.notice}</Notice>}
      {action.error && <Notice tone="danger" onDismiss={action.clear}>{action.error}</Notice>}
      <Panel>
        <Toolbar value={section.draft} onChange={section.setDraft} onSubmit={section.applySearch} placeholder="Search plan or state" />
        <SectionState section={section}>
          <DataTable columns={columns} rows={section.rows} rowKey={row => row.id} empty="No subscription requests match this search." />
          <Pager total={section.total} limit={section.limit} offset={section.offset} onChange={section.goTo} />
        </SectionState>
      </Panel>

      <ActionDialog
        open={Boolean(dialog)}
        title={dialog?.mode === 'subscriptions.approve' ? 'Approve subscription' : 'Reject subscription'}
        description={`${dialog?.row?.plan_label || dialog?.row?.plan_code || ''}. Revision ${dialog?.row?.revision ?? '—'}.`}
        fields={[REASON_FIELD]}
        submitLabel={dialog?.mode === 'subscriptions.approve' ? 'Approve' : 'Reject'}
        busy={action.busy}
        error={action.error}
        onClose={() => { if (!action.busy) setDialog(null); }}
        onSubmit={values => action.run(dialog.mode, {
          subscription_id: dialog.row.id,
          revision: Number(dialog.row.revision),
          reason: values.reason,
        })}
      />
    </div>
  );
}
