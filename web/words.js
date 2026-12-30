// The few sentences made from numbers, as the app says them.
const NUMBERS = ['No', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve'];
const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

export const number = n => n < NUMBERS.length ? NUMBERS[n] : String(n);
const day = s => new Date(s.length === 10 ? s + 'T12:00:00' : s);
export const weekday = s => DAYS[day(s).getDay()];
export const dayAndMonth = s => `${day(s).getDate()} ${MONTHS[day(s).getMonth()]}`;
export const pieceDate = p => !p.date ? '' : p.date_by === 'month' ? `${MONTHS[day(p.date).getMonth()]} ${day(p.date).getFullYear()}` : `${dayAndMonth(p.date)} ${day(p.date).getFullYear()}`;

export const countLine = (all, far) => all === 0 ? 'Nothing came overnight.'
  : `${number(all)} came overnight.${far > 0 ? ` ${number(far)} from far away.` : ''}`;
export const flowerLine = n => `${number(n)} ${n === 1 ? 'flower' : 'flowers'}`;

export function notReadyLine(readyAt) {
  const line = "Today's is not here yet.", at = readyAt && new Date(readyAt);
  if (!at || at <= new Date()) return line;
  return `${line} It should be by ${String(at.getHours()).padStart(2, '0')}:${String(at.getMinutes()).padStart(2, '0')}.`;
}

export const authorLine = names => names.slice(0, 6).join(', ') + (names.length > 6 ? ` and ${names.length - 6} more` : '');

export function length(p) {
  if (p.kind === 'arxiv' && p.pages > 0) return `${p.pages} ${p.pages === 1 ? 'page' : 'pages'}`;
  return p.minutes > 0 ? `${p.minutes} min` : '';
}
export const meta = p => [p.source, length(p)].filter(Boolean).join(' · ');
export const begun = p => p.vote === 'no' || !(p.progress >= 1 && p.progress <= 99) ? '' : `${p.progress} %`;

export const notFromArticle = 'Not from the article', articleSilent = 'The article does not say.';
export const stoppedEarly = 'The answer stopped early.', askAgain = 'Ask again';
