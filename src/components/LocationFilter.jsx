import { useEffect, useId, useRef, useState } from 'react';

// A compact, scrollable location picker. The native datalist can open a very
// tall browser-controlled list, so this keeps the panel inside the page.
export default function LocationFilter({ value, onChange, locations = [], placeholder = 'Choose or enter a town' }) {
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);
  const rootRef = useRef(null);
  const listId = useId();
  const query = value.trim().toLowerCase();
  const matches = locations.filter(location => !query || location.toLowerCase().includes(query));
  const options = [{ label: 'All locations', value: '' }, ...matches.map(location => ({ label: location, value: location }))];

  useEffect(() => {
    if (!open) return;
    function close(event) {
      if (!rootRef.current?.contains(event.target)) {
        setOpen(false);
        setActive(-1);
      }
    }
    document.addEventListener('pointerdown', close);
    return () => document.removeEventListener('pointerdown', close);
  }, [open]);

  function choose(next) {
    onChange(next);
    setOpen(false);
    setActive(-1);
  }

  function onKeyDown(event) {
    if (event.key === 'Escape') {
      setOpen(false);
      setActive(-1);
    } else if (event.key === 'ArrowDown') {
      event.preventDefault();
      setOpen(true);
      setActive(index => Math.min(index + 1, options.length - 1));
    } else if (event.key === 'ArrowUp') {
      event.preventDefault();
      setActive(index => Math.max(index - 1, 0));
    } else if (event.key === 'Enter' && open && active >= 0) {
      event.preventDefault();
      choose(options[active].value);
    }
  }

  return (
    <span className="location-filter-control" ref={rootRef} onBlur={event => {
      if (!rootRef.current?.contains(event.relatedTarget)) {
        setOpen(false);
        setActive(-1);
      }
    }}>
      <input
        role="combobox"
        aria-expanded={open}
        aria-controls={listId}
        aria-autocomplete="list"
        aria-activedescendant={open && active >= 0 ? `${listId}-${active}` : undefined}
        autoComplete="off"
        value={value}
        onChange={event => {
          onChange(event.target.value);
          setOpen(true);
          setActive(-1);
        }}
        onFocus={() => setOpen(true)}
        onClick={() => setOpen(true)}
        onKeyDown={onKeyDown}
        placeholder={placeholder}
      />
      {open && (
        <div className="location-filter-panel" role="listbox" id={listId} aria-label="Locations">
          {options.map((option, index) => (
            <button
              type="button"
              role="option"
              id={`${listId}-${index}`}
              key={option.value || 'all'}
              aria-selected={option.value === value}
              data-active={active === index}
              onMouseDown={event => event.preventDefault()}
              onMouseEnter={() => setActive(index)}
              onClick={() => choose(option.value)}
            >
              {option.label}
            </button>
          ))}
          {!matches.length && <p className="location-filter-empty">No matching places. Keep typing to use your own town.</p>}
        </div>
      )}
    </span>
  );
}
