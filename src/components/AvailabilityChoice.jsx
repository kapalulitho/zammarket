const options = [
  ['now', 'Available now'],
  ['date', 'Choose a date'],
];

// Two clear choices are easier to tap than a dropdown with two options.
export default function AvailabilityChoice({ value, onChange, name = 'availability' }) {
  return (
    <div className="availability-choice" role="radiogroup" aria-label="Availability">
      {options.map(([optionValue, label]) => (
        <label key={optionValue} className={value === optionValue ? 'is-active' : undefined}>
          <input
            type="radio"
            name={name}
            value={optionValue}
            checked={value === optionValue}
            onChange={() => onChange(optionValue)}
          />
          <span>{label}</span>
        </label>
      ))}
    </div>
  );
}
