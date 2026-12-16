// Sleep's three times (n2 #7445, #12494) are worked out from this browser's
// clock, and the server stores the instant and these words for it, in your
// time. The board, the iPhone and the Penstar each send them (n3 #5757).
window.n3Sleep = {
  at(kind) {
    const now = new Date(), t = new Date(now);
    if (kind === 'hours') return new Date(now.getTime() + 2 * 3600 * 1000);
    t.setHours(9, 0, 0, 0);
    if (kind === 'monday') { do { t.setDate(t.getDate() + 1); } while (t.getDay() !== 1); return t; }
    if (t <= now) t.setDate(t.getDate() + 1);
    return t;
  },
  body(kind) {
    const t = this.at(kind);
    const day = t.toLocaleDateString(undefined, {weekday: 'short'});
    const time = t.toLocaleTimeString(undefined, {hour: 'numeric', minute: '2-digit'});
    return {until: t.getTime(), note: `until ${day} ${time}`};
  },
};
