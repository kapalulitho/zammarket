// Shared field definitions for administrative action dialogs.
export const REASON_FIELD = Object.freeze({
  name: 'reason',
  label: 'Recorded reason',
  type: 'textarea',
  required: true,
  rows: 3,
  placeholder: 'Explain the decision for the audit log (10+ characters).',
  maxLength: 500,
});