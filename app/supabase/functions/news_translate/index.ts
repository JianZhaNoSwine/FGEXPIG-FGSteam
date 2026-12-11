import { corsHeaders, json } from '../_shared/map.ts';

type Article = { id: string; title: string; body: string };

const SYSTEM_PROMPT = [
  'You translate Fall Guys game news from English into Simplified Chinese.',
  'Keep official names consistent: Fall Guys = 糖豆人, Showdown = 对决,',
  'Show-Bucks = 星耀币, Kudos = 荣耀值, Crown = 皇冠, Bean = 豆子,',
  'Fame Pass = 声誉之券, Epic Games Store = EPIC商城.',
  'Convert dates into Chinese form: "2026-12-10" becomes "2026年12月10日"; apply the same pattern to all dates.',
  'Keep numbers and URLs unchanged. Do not add extra spaces around numbers or punctuation; the app handles spacing automatically.',
  'Output natural, concise Chinese.',
  'Return a JSON object only, with keys "items" mapping to an array of',
  'objects that each have exactly "id", "title", "body" (the translated text).',
  'The "id" must be copied verbatim from the input.',
].join(' ');

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);

  try {
    const body = await req.json();
    const items = Array.isArray(body?.items) ? (body.items as Article[]) : [];
    if (items.length === 0) return json({ items: [] });

    const apiKey = Deno.env.get('DEEPSEEK_API_KEY') ?? '';
    if (!apiKey) return json({ error: 'missing DEEPSEEK_API_KEY' }, 500);

    const clean = items
      .slice(0, 30)
      .map((it) => ({
        id: String(it.id ?? ''),
        title: String(it.title ?? ''),
        body: String(it.body ?? '').slice(0, 2000),
      }))
      .filter((it) => it.title || it.body);

    const response = await fetch('https://api.deepseek.com/v1/chat/completions', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${apiKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        model: 'deepseek-flash',
        messages: [
          { role: 'system', content: SYSTEM_PROMPT },
          { role: 'user', content: JSON.stringify(clean) },
        ],
        response_format: { type: 'json_object' },
        temperature: 0.2,
      }),
    });

    if (!response.ok) {
      return json({ error: `upstream ${response.status}`, items: [] }, 502);
    }

    const completion = await response.json();
    const content = completion?.choices?.[0]?.message?.content;
    if (typeof content !== 'string' || !content.trim()) {
      return json({ error: 'empty translation', items: [] }, 502);
    }

    let parsed: { items?: Array<{ id?: string; title?: string; body?: string }> };
    try {
      parsed = JSON.parse(content);
    } catch {
      return json({ error: 'invalid translation json', items: [] }, 502);
    }

    const translated = new Map<string, { title: string; body: string }>();
    for (const row of parsed.items ?? []) {
      if (!row || typeof row.id !== 'string') continue;
      translated.set(row.id, {
        title: String(row.title ?? ''),
        body: String(row.body ?? ''),
      });
    }

    // 逐条回填：缺译文的条目保留空串，客户端据此回退英文原文。
    const result = clean.map((it) => {
      const t = translated.get(it.id);
      return {
        id: it.id,
        title_zh: t?.title ?? '',
        body_zh: t?.body ?? '',
      };
    });

    return json({ items: result });
  } catch (error) {
    return json({ error: String(error), items: [] }, 500);
  }
});
