// 服务端定时抓取 Fandom「Latest News」，经 news_translate 的 DeepSeek 提示词
// 增量翻译后，调用 news_upsert RPC 写回 542_others_news。
// 由 pg_cron 在北京时间 01:00 / 13:00（UTC 17:00 / 05:00）触发，不依赖客户端在线。
// 与 news_store.dart 的 _parse/_clean/_slug/_imageUrls 口径保持一致。
import { corsHeaders, json } from '../_shared/map.ts';

type Article = { id: string; title: string; body: string };
type ParsedNews = { title: string; body: string; imageName: string | null };

const WIKI_API = 'https://fallguysultimateknockout.fandom.com/api.php';
const WIKI_PAGE =
  'https://fallguysultimateknockout.fandom.com/wiki/Fall_Guys:_Ultimate_Knockout_Wiki';

const SYSTEM_PROMPT = [
  'You translate Fall Guys game news from English into Simplified Chinese.',
  'Keep official names consistent: Fall Guys = 糖豆人, Showdown = 对决,',
  'Show-Bucks = 星耀币, Kudos = 荣耀值, Crown = 皇冠, Bean = 豆子,',
  'Fame Pass = 声誉之券, Epic Games Store = EPIC商城.',
  'Convert dates into Chinese form: "2026-12-10" becomes "2026年12月10日"; apply the same pattern to all dates.',
  'Keep numbers and URLs unchanged. Do not add extra spaces around numbers or punctuation; the app handles spacing automatically.',
  'Output natural, concise Chinese.',
  'Return a JSON object only, with keys "items" mapping to an array of',
  'objects that each have exactly "id", "title_zh", "body_zh" (the translated text).',
  'The "id" must be copied verbatim from the input.',
].join(' ');

async function getJson(url: string): Promise<Record<string, unknown> | null> {
  try {
    const res = await fetch(url, {
      headers: {
        'User-Agent': 'FGSteam/2.0 (news reader)',
        'Cache-Control': 'no-cache',
      },
    });
    if (res.status !== 200) return null;
    const text = await res.text();
    if (!text) return null;
    const decoded = JSON.parse(text);
    return decoded && typeof decoded === 'object' && !Array.isArray(decoded)
      ? (decoded as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

function slug(title: string): string {
  const bytes = new TextEncoder().encode(title);
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

function clean(raw: string): string {
  let text = raw;
  text = text.replace(/\[\[File:[^\]]*\]\]/g, '');
  text = text.replace(/\[\[([^\]|]+)\|([^\]]+)\]\]/g, (_m, _a, b: string) => b.trim());
  text = text.replace(/\[\[([^\]]+)\]\]/g, (_m, a: string) => a.trim());
  text = text.replace(/\[https?:\/\/[^\s\]]+\s+([^\]]+)\]/g, (_m, a: string) => a.trim());
  text = text.replace(/\{\{Date\|([^}]+)\}\}/gi, (_m, a: string) => a.trim());
  text = text.replace(/\{\{Kudos\|([^}]+)\}\}/gi, (_m, a: string) => `${a.trim()} Kudos`);
  text = text.replace(/\{\{[^{}|]+\|[^{}]+\}\}/g, (m) => m.split('|').pop()!.replace(/\}\}$/, ''));
  text = text.replace(/\{\{[^{}]+\}\}/g, '');
  text = text.replace(/<br\s*\/?>/gi, '\n');
  text = text.replace(/<[^>]+>/g, '');
  text = text.replace(/'{2,5}/g, '');
  text = text.replace(/\n{3,}/g, '\n\n');
  return text.trim();
}

function parseWikitext(wikitext: string): ParsedNews[] {
  const marker = '==Latest News:==';
  const at = wikitext.indexOf(marker);
  if (at < 0) return [];
  const section = wikitext.slice(at + marker.length);
  const titlePattern = /^===\s*(.+?)\s*===\s*$/gm;
  const matches = Array.from(section.matchAll(titlePattern));
  const result: ParsedNews[] = [];
  for (let i = 0; i < matches.length; i++) {
    const match = matches[i];
    const title = (match[1] ?? '').trim();
    const start = (match.index ?? 0) + match[0].length;
    const end = i + 1 < matches.length ? (matches[i + 1].index ?? section.length) : section.length;
    let segment = section.slice(start, end).trim();
    const nextSection = /^==[^=]/m.exec(segment);
    if (nextSection) segment = segment.slice(0, nextSection.index).trim();
    if (!title) continue;
    const imageName = /\[\[File:([^\]|]+)/.exec(segment)?.[1]?.trim() ?? null;
    result.push({ title, body: clean(segment), imageName });
  }
  return result;
}

async function imageUrls(names: string[]): Promise<Record<string, string>> {
  if (names.length === 0) return {};
  const titles = names.map((n) => `File:${n}`).join('|');
  const url = `${WIKI_API}?action=query&titles=${encodeURIComponent(titles)}&prop=imageinfo&iiprop=url&format=json`;
  const decoded = await getJson(url);
  const result: Record<string, string> = {};
  const query = decoded?.query as Record<string, unknown> | undefined;
  const pages = query?.pages as Record<string, unknown> | undefined;
  if (!pages) return result;
  for (const page of Object.values(pages)) {
    if (!page || typeof page !== 'object') continue;
    const p = page as Record<string, unknown>;
    const title = String(p.title ?? '');
    if (!title.startsWith('File:')) continue;
    const info = p.imageinfo;
    if (Array.isArray(info) && info.length > 0 && info[0] && typeof info[0] === 'object') {
      const u = (info[0] as Record<string, unknown>).url;
      if (typeof u === 'string' && u) result[title.slice(5)] = u;
    }
  }
  return result;
}

async function translate(
  items: Article[],
  apiKey: string,
): Promise<Record<string, { title_zh: string; body_zh: string }>> {
  const result: Record<string, { title_zh: string; body_zh: string }> = {};
  if (items.length === 0 || !apiKey) return result;
  const cleanItems = items.slice(0, 30).map((it) => ({
    id: it.id,
    title: it.title,
    body: it.body.slice(0, 2000),
  }));
  const res = await fetch('https://api.deepseek.com/v1/chat/completions', {
    method: 'POST',
    headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model: 'deepseek-flash',
      messages: [
        { role: 'system', content: SYSTEM_PROMPT },
        { role: 'user', content: JSON.stringify(cleanItems) },
      ],
      response_format: { type: 'json_object' },
      temperature: 0.2,
    }),
  });
  if (!res.ok) return result;
  const completion = await res.json();
  const content = completion?.choices?.[0]?.message?.content;
  if (typeof content !== 'string' || !content.trim()) return result;
  let parsed: { items?: Array<{ id?: string; title_zh?: string; body_zh?: string }> };
  try {
    parsed = JSON.parse(content);
  } catch {
    return result;
  }
  for (const row of parsed.items ?? []) {
    if (!row || typeof row.id !== 'string') continue;
    result[row.id] = {
      title_zh: String(row.title_zh ?? ''),
      body_zh: String(row.body_zh ?? ''),
    };
  }
  return result;
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });
  if (req.method !== 'POST' && req.method !== 'GET') {
    return json({ error: 'method not allowed' }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const deepseekKey = Deno.env.get('DEEPSEEK_API_KEY') ?? '';
    if (!supabaseUrl || !serviceKey) {
      return json({ ok: false, error: 'missing supabase env' }, 500);
    }

    const wiki = await getJson(
      `${WIKI_API}?action=parse&page=${encodeURIComponent('Template:Gamedescription')}&prop=wikitext&format=json`,
    );
    const wikitext = (wiki?.parse as Record<string, unknown> | undefined)?.wikitext as
      | Record<string, unknown>
      | undefined;
    const raw = typeof wikitext?.['*'] === 'string' ? (wikitext['*'] as string) : '';
    const parsed = parseWikitext(raw);
    if (parsed.length === 0) return json({ ok: false, error: 'empty parse', count: 0 }, 502);

    const imageNames = Array.from(new Set(parsed.map((p) => p.imageName).filter((n): n is string => !!n)));
    const urls = await imageUrls(imageNames);

    // 读取云端现状，仅新增或原文变化的条目送 DeepSeek，未变化复用译文。
    const existingRes = await fetch(
      `${supabaseUrl}/rest/v1/542_others_news?select=id,title,body,title_zh,body_zh`,
      { headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}` } },
    );
    const existingRows: Array<Record<string, unknown>> = existingRes.ok
      ? await existingRes.json()
      : [];
    const existing = new Map<string, Record<string, unknown>>(
      existingRows.map((r) => [String(r.id ?? ''), r]),
    );

    const stamp = new Date().toISOString();
    const rows: Record<string, unknown>[] = [];
    const toTranslate: Article[] = [];
    for (let i = 0; i < parsed.length; i++) {
      const item = parsed[i];
      const id = slug(item.title);
      const row: Record<string, unknown> = {
        id,
        title: item.title,
        body: item.body,
        image_url: item.imageName ? (urls[item.imageName] ?? null) : null,
        source_url: WIKI_PAGE,
        rank: i,
        fetched_at: stamp,
      };
      const old = existing.get(id);
      const unchanged =
        old != null && String(old.title ?? '') === item.title && String(old.body ?? '') === item.body;
      if (unchanged) {
        if (typeof old.title_zh === 'string' && old.title_zh) row.title_zh = old.title_zh;
        if (typeof old.body_zh === 'string' && old.body_zh) row.body_zh = old.body_zh;
      } else {
        toTranslate.push({ id, title: item.title, body: item.body });
      }
      rows.push(row);
    }

    if (toTranslate.length > 0) {
      const translated = await translate(toTranslate, deepseekKey);
      for (const row of rows) {
        const zh = translated[String(row.id)];
        if (zh) {
          if (zh.title_zh) row.title_zh = zh.title_zh;
          if (zh.body_zh) row.body_zh = zh.body_zh;
        }
      }
    }

    const upsertRes = await fetch(`${supabaseUrl}/rest/v1/rpc/news_upsert`, {
      method: 'POST',
      headers: {
        apikey: serviceKey,
        Authorization: `Bearer ${serviceKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ p_items: rows }),
    });
    if (!upsertRes.ok) {
      return json({ ok: false, error: `upsert ${upsertRes.status}`, count: rows.length }, 502);
    }
    const upsertResult = await upsertRes.json();
    return json({
      ok: true,
      count: rows.length,
      translated: toTranslate.length,
      fetched_at: stamp,
      rpc: upsertResult,
    });
  } catch (error) {
    return json({ ok: false, error: String(error) }, 500);
  }
});
