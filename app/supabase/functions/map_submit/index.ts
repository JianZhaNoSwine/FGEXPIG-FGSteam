import { corsHeaders, computeStats, dayKeyUtc, json, nextAllowed, nonNegativeInt, readBody, serviceClient, validCode } from '../_shared/map.ts';

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  try {
    const body = await readBody(req);
    const token = String(body.token ?? '');
    const blockId = String(body.blockId ?? '');
    const results = Array.isArray(body.results) ? body.results : [];
    if (!token || !blockId) return json({ error: 'missing token or block' }, 400);
    const supabase = serviceClient();
    const now = new Date();
    const today = dayKeyUtc(now);

    const { data: block, error: blockError } = await supabase
      .from('323_commu_task').select('id,codes,status,completed_codes')
      .eq('id', blockId).eq('owner_token', token).maybeSingle();
    if (blockError || !block) return json({ error: 'invalid block' }, 401);
    if (block.status !== 'active') return json({ ok: true, completed: true });

    const codes: string[] = block.codes ?? [];
    const { data: meta } = await supabase.from('241_library_codes').select('code,activity_id,label').in('code', codes);
    const metaByCode = new Map((meta ?? []).map((row) => [row.code, row]));
    const completed = new Set<string>(block.completed_codes ?? []);

    for (const raw of results) {
      const item = raw && typeof raw === 'object' ? raw as Record<string, unknown> : {};
      const code = validCode(item.code);
      if (!code || !codes.includes(code) || completed.has(code)) continue;
      const status = String(item.status ?? 'ok');

      if (status === 'retry_after' || status === 'error') {
        const retryMs = Math.min(Math.max(Number(item.retryAfterMs) || 0, 0), 6 * 3600000);
        const pauseMs = retryMs > 0 ? retryMs : 15 * 60000;
        await supabase.from('521_others_heartbeat').update({
          paused_until: new Date(now.getTime() + pauseMs).toISOString(),
          active_block: null,
        }).eq('token', token);
        await supabase.from('323_commu_task').update({ status: 'failed' }).eq('id', blockId);
        return json({ ok: true, completed: false, pausedUntil: new Date(now.getTime() + pauseMs).toISOString() });
      }
      if (status === 'network') continue;

      const { data: state } = await supabase.from('322_commu_ban').select('next_allowed_at').eq('code', code).maybeSingle();
      if (state?.next_allowed_at && Date.parse(state.next_allowed_at) > now.getTime()) {
        completed.add(code);
        continue;
      }

      if (status === 'notfound') {
        await supabase.from('322_commu_ban').upsert({
          code,
          skip_day: today,
          next_allowed_at: new Date(now.getTime() + 12 * 3600000).toISOString(),
          updated_at: now.toISOString(),
        });
        completed.add(code);
        continue;
      }

      const plays = nonNegativeInt(item.plays);
      const likes = nonNegativeInt(item.likes);
      const dislikes = nonNegativeInt(item.dislikes);
      if (plays === null || likes === null || dislikes === null) continue;
      const publishedRaw = String(item.published ?? '').trim();
      const publishedMs = publishedRaw ? Date.parse(publishedRaw) : 0;
      const published = Number.isFinite(publishedMs) && publishedMs > 0 ? new Date(publishedMs).toISOString() : null;
      const derived = computeStats(plays, likes, dislikes);
      const clientRate = Number(item.likeRate);
      const clientRatio = Number(item.likeRatio);
      const likeRate = Number.isFinite(clientRate) && clientRate >= 0 ? clientRate : derived.likeRate;
      const likeRatio = Number.isFinite(clientRatio) ? clientRatio : derived.likeRatio;
      const info = metaByCode.get(code);

      await supabase.from('321_commu_maps').upsert({
        code,
        activity_id: info?.activity_id ?? null,
        label: info?.label ?? code,
        plays,
        likes,
        dislikes,
        published,
        like_rate: likeRate,
        like_ratio: likeRatio,
        score: derived.score,
        refreshed_day: today,
        fetched_at: now.toISOString(),
        source: 'client',
      });
      await supabase.from('322_commu_ban').upsert({
        code,
        last_fetched_at: now.toISOString(),
        next_allowed_at: nextAllowed(published, plays, now),
        skip_day: null,
        updated_at: now.toISOString(),
      });
      completed.add(code);
    }

    const allDone = codes.every((code) => completed.has(code));
    await supabase.from('323_commu_task').update({
      completed_codes: Array.from(completed),
      status: allDone ? 'completed' : 'active',
    }).eq('id', blockId);
    if (allDone) await supabase.from('521_others_heartbeat').update({ active_block: null }).eq('token', token);
    return json({ ok: true, completed: allDone });
  } catch (error) {
    return json({ error: String(error) }, 500);
  }
});
