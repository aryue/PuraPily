import { preferences } from '@kit.ArkData';

export function readSearchHistory(pref: preferences.Preferences): string[] {
  try {
    const words = JSON.parse(pref.getSync('searchHistory', '[]') as string) as string[];
    if (Array.isArray(words)) return words.filter(word => typeof word === 'string' && !!word);
  } catch (_) {}
  return [];
}

export function rememberSearchWord(pref: preferences.Preferences, keyword: string): string[] {
  const words = [keyword, ...readSearchHistory(pref).filter(word => word !== keyword)].slice(0, 30);
  pref.putSync('searchHistory', JSON.stringify(words));
  pref.flushSync();
  return words;
}
