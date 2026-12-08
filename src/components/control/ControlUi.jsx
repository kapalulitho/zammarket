import {useEffect, useId, useState} from 'react';

export function Notice({tone = 'info', children, onDismiss}) {
  if (!children) return null;
  return (
    <p className={`cc-notice cc-notice-${tone}`} role={tone === 'danger' ? 'alert' : 'status'}>
      <span>{children}</span>
      {onDismiss && <button type="button" className="cc-link" onClick={onDismiss}>Dismiss</button>}
    </p>
  );
}

export function Panel({title, description, actions, children, className = ''}) {
  return (
    <section className={`cc-panel ${className}`.trim()}>
      {(title || actions) && (
        <header className="cc-panel-head">
          <div>
            {title && <h2>{title}</h2>}
            {description && <p className="cc-muted">{description}</p>}
          </div>
          {actions && <div className="cc-panel-actions">{actions}</div>}
        </header>
      )}
      {children}
    </section>
  );
}

export function Toolbar({value, onChange, onSubmit, placeholder = 'Search', children}) {
  return (
    <form className="cc-toolbar" onSubmit={event => { event.preventDefault(); onSubmit?.(); }}>
      <input
        type="search"
        value={value}
        onChange={event => onChange(event.target.value)}
        placeholder={placeholder}
        aria-label={placeholder}
      />
      <button type="submit" className="cc-secondary">Search</button>
      {children}
    </form>
  );
}

export function DataTable({columns, rows, empty = 'No records found.', rowKey = row => row.id}) {
  return (
    <div className="cc-table-wrap">
      <table className="cc-table">
        <thead>
          <tr>{columns.map(column => <th key={column.key} scope="col">{column.label}</th>)}</tr>
        </thead>
        <tbody>
          {rows.length === 0 ? (
            <tr><td colSpan={columns.length} className="cc-empty">{empty}</td></tr>
          ) : rows.map((row, index) => (
            <tr key={rowKey(row) ?? index}>
              {columns.map(column => (
                <td key={column.key} data-label={column.label}>
                  {column.render ? column.render(row) : displayValue(row[column.key])}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function displayValue(value) {
  if (value === null || value === undefined || value === '') return '—';
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  return String(value);
}

export function Badge({tone = 'muted', children}) {
  if (children === null || children === undefined || children === '') return null;
  return <span className={`cc-badge cc-badge-${tone}`}>{children}</span>;
}

export function Pager({total, limit, offset, onChange}) {
  const from = total === 0 ? 0 : offset + 1;
  const to = Math.min(total, offset + limit);
  return (
    <div className="cc-pager">
      <span>{from}–{to} of {total}</span>
      <div>
        <button type="button" className="cc-secondary" disabled={offset === 0} onClick={() => onChange(Math.max(0, offset - limit))}>Previous</button>
        <button type="button" className="cc-secondary" disabled={to >= total} onClick={() => onChange(offset + limit)}>Next</button>
      </div>
    </div>
  );
}

export function Loading({label = 'Loading…'}) {
  return <p className="cc-status" role="status"><span className="control-spinner" />{label}</p>;
}

export function ErrorState({message, onRetry}) {
  return (
    <div className="cc-error-box" role="alert">
      <p>{message}</p>
      {onRetry && <button type="button" className="cc-secondary" onClick={onRetry}>Try again</button>}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Dialog with declarative fields. Values are strings (or booleans for checkbox).
// ---------------------------------------------------------------------------
export function ActionDialog({
  open,
  title,
  description,
  fields = [],
  submitLabel = 'Save',
  busy = false,
  error = '',
  notice = '',
  onClose,
  onSubmit,
}) {
  const formId = useId();
  const [values, setValues] = useState({});

  useEffect(() => {
    if (!open) return;
    const next = {};
    for (const field of fields) {
      const fallback = field.type === 'checkbox'
        ? false
        : field.type === 'select'
          ? (field.options?.[0]?.value ?? '')
          : '';
      next[field.name] = field.value ?? fallback;
    }
    setValues(next);
    // Intentionally only when the dialog opens: field edits must not reset input.
    // oxlint-disable-next-line react/exhaustive-deps, react/set-state-in-effect
  }, [open]);

  if (!open) return null;

  function update(name, value) {
    setValues(current => ({...current, [name]: value}));
  }

  function submit(event) {
    event.preventDefault();
    onSubmit?.(values);
  }

  return (
    <div className="cc-dialog-backdrop" role="presentation" onMouseDown={event => { if (event.target === event.currentTarget && !busy) onClose?.(); }}>
      <div className="cc-dialog" role="dialog" aria-modal="true" aria-labelledby={`${formId}-title`}>
        <header>
          <h2 id={`${formId}-title`}>{title}</h2>
          <button type="button" className="cc-icon-button" aria-label="Close" onClick={onClose} disabled={busy}>×</button>
        </header>
        {description && <p className="cc-muted">{description}</p>}
        <form id={formId} onSubmit={submit} className="cc-form">
          {fields.map(field => (
            <label key={field.name} className={field.type === 'checkbox' ? 'cc-check' : undefined}>
              {field.type === 'checkbox' ? (
                <>
                  <input
                    type="checkbox"
                    name={field.name}
                    checked={Boolean(values[field.name])}
                    onChange={event => update(field.name, event.target.checked)}
                  />
                  <span>{field.label}</span>
                </>
              ) : (
                <>
                  <span>{field.label}{field.required && <em aria-hidden="true"> *</em>}</span>
                  {field.type === 'select' ? (
                    <select
                      name={field.name}
                      value={values[field.name] ?? ''}
                      onChange={event => update(field.name, event.target.value)}
                      required={field.required}
                    >
                      {(field.options ?? []).map(option => (
                        <option key={option.value} value={option.value}>{option.label}</option>
                      ))}
                    </select>
                  ) : field.type === 'textarea' ? (
                    <textarea
                      name={field.name}
                      rows={field.rows ?? 4}
                      value={values[field.name] ?? ''}
                      placeholder={field.placeholder}
                      required={field.required}
                      maxLength={field.maxLength}
                      onChange={event => update(field.name, event.target.value)}
                    />
                  ) : (
                    <input
                      type={field.type ?? 'text'}
                      name={field.name}
                      value={values[field.name] ?? ''}
                      placeholder={field.placeholder}
                      required={field.required}
                      min={field.min}
                      max={field.max}
                      step={field.step}
                      onChange={event => update(field.name, event.target.value)}
                    />
                  )}
                  {field.hint && <small className="cc-muted">{field.hint}</small>}
                </>
              )}
            </label>
          ))}
          {error && <p className="cc-inline-error" role="alert">{error}</p>}
          {notice && <p className="cc-inline-notice" role="status">{notice}</p>}
          <div className="cc-dialog-actions">
            <button type="button" className="cc-secondary" onClick={onClose} disabled={busy}>Cancel</button>
            <button type="submit" className="cc-primary" disabled={busy}>{busy ? 'Working…' : submitLabel}</button>
          </div>
        </form>
      </div>
    </div>
  );
}

export function SectionHeader({title, description, children}) {
  return (
    <header className="cc-section-head">
      <div>
        <h1>{title}</h1>
        {description && <p className="cc-lede">{description}</p>}
      </div>
      {children && <div className="cc-section-actions">{children}</div>}
    </header>
  );
}
