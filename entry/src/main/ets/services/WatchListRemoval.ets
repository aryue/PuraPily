import { UIContext } from '@kit.ArkUI';
import { WatchHistoryItem } from '../model/WatchHistoryItem';

/** Freeze visible targets before opening the dialog. No clear-all fallback, even for a full selection. */
export async function removeWatchEntries(ui: UIContext, rows: WatchHistoryItem[], history: boolean,
  current: () => boolean, remove: (key: string) => Promise<boolean>): Promise<Set<string>> {
  const targets = new Set<string>();
  for (const row of rows) {
    const key = history ? row.historyKey : (row.aid > 0 ? String(row.aid) : '');
    if (key) targets.add(key);
  }
  const removed = new Set<string>();
  if (!targets.size || !current()) return removed;
  const prompt = ui.getPromptAction();
  const label = history ? '删除' : '移除';
  const what = targets.size === 1 ? '「' + rows[0].title + '」' : '选中的 ' + targets.size + ' 项';
  try {
    const answer = await prompt.showDialog({
      title: history ? '删除观看历史' : '移出稍后再看',
      message: history ? '确定删除' + what + '的观看记录吗？' : '确定将' + what + '移出稍后再看吗？',
      buttons: [{ text: '取消', color: '#858B92' }, { text: label, color: '#E44654' }]
    });
    if (answer.index !== 1) return removed;
  } catch (_) { return removed; }

  // Do not retry a failed write automatically. Stop a long queue if the session or network is unavailable.
  let consecutiveFailures = 0;
  for (const key of Array.from(targets)) {
    if (!current() || consecutiveFailures >= 3) break;
    let ok = false;
    try { ok = await remove(key); } catch (_) {}
    if (ok) {
      removed.add(key);
      consecutiveFailures = 0;
    } else {
      consecutiveFailures++;
    }
  }
  if (current()) {
    const missed = targets.size - removed.size;
    const message = missed ? missed + ' 项未' + label + '，请重试' : '已' + label + ' ' + removed.size + ' 项';
    try { prompt.showToast({ message: message }); } catch (_) {}
  }
  return removed;
}
