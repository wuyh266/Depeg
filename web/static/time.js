const DAY_MS = 86400000;
const BEIJING_OFFSET_MS = 8 * 3600000;

export function beijingISO(value) {
  if (value === null || value === undefined || value === '') return '';
  const timestamp = new Date(value).getTime();
  return Number.isFinite(timestamp) ? new Date(timestamp + BEIJING_OFFSET_MS).toISOString() : '';
}

export const beijingDate = value => beijingISO(value).slice(0, 10) || '—';
export const beijingDateTime = value => beijingISO(value).slice(0, 16).replace('T', ' ') || '—';

export function beijingDayStart(date) {
  return Date.parse(date + 'T00:00:00+08:00');
}

export function beijingDefaultDates(value, days) {
  const to = beijingDate(value);
  const from = beijingDate(beijingDayStart(to) - (days - 1) * DAY_MS);
  return {from, to};
}
