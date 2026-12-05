import { corsHeaders, dayKeyUtc, json, readBody, serviceClient, validCode } from '../_shared/map.ts';

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  try {
    const body = await readBody(req);
    const token = String(body.token ?? '');
    if (!token) return json({ error: 'missing token' }, 400);
    const supabase = serviceClient();
    const now = new Date();
    const today = dayKeyUtc(now);

    const { data: session, error: sessionError } = await supabase
      .from('521_others_heartbeat').select('*').eq('token', token).maybeSingle();
    if (sessionError || !session) return json({ error: 'invalid token' }, 401);
    if (session.paused_until && Date.parse(session.paused_until) > now.getTime()) {
      return json({ blockId: null, codes: [], pausedUntil: session.paused_until });
    }
    await supabase.from('521_others_heartbeat').update({ heartbeat_at: now.toISOString() }).eq('token', token);

    if (session.active_block) {
      const { data: existing } = await supabase
        .from('323_commu_task').select('id,codes,status,expires_at')
        .eq('id', session.active_block).maybeSingle();
      if (existing && existing.status === 'active' && Date.parse(existing.expires_at) > now.getTime()) {
        const { data: codes } = await supabase.from('241_library_codes').select('activity_id,label,code').in('code', existing.codes);
        const order = new Map(existing.codes.map((code: string, index: number) => [code, index]));
        const items = (codes ?? [])
          .filter((row) => validCode(row.code))
          .sort((a, b) => (order.get(a.code) ?? 0) - (order.get(b.code) ?? 0))
          .map((row) => ({ code: row.code, activityId: row.activity_id, label: row.label }));
        return json({ blockId: existing.id, codes: items, pausedUntil: null });
      }
      await supabase.from('323_commu_task').update({ status: 'expired' }).eq('id', session.active_block);
      await supabase.from('521_others_heartbeat').update({ active_block: null }).eq('token', token);
    }

    const [codesRes, stateRes, blocksRes, activitiesRes] = await Promise.all([
      supabase.from('241_library_codes').select('code,activity_id,label').limit(1000),
      supabase.from('322_commu_ban').select('code,last_fetched_at,next_allowed_at,skip_day').limit(1000),
      supabase.from('323_commu_task').select('id,codes,expires_at').eq('status', 'active'),
      supabase.from('111_shop_activities').select('id,sort_order').limit(1000),
    ]);
    if (codesRes.error) throw codesRes.error;
    const stateByCode = new Map((stateRes.data ?? []).map((row) => [row.code, row]));
    const busy = new Set<string>();
    const expiredIds: string[] = [];
    for (const block of blocksRes.data ?? []) {
      // 客户端中途退出会留下永远 active 的块；过期块不再占码，直接回收。
      if (block.expires_at && Date.parse(block.expires_at) <= now.getTime()) {
        expiredIds.push(block.id);
      } else {
        for (const code of block.codes ?? []) busy.add(code);
      }
    }
    if (expiredIds.length) {
      await supabase.from('323_commu_task').update({ status: 'expired' }).in('id', expiredIds);
    }
    const sortByActivity = new Map((activitiesRes.data ?? []).map((row) => [row.id, Number(row.sort_order) || 0]));
    const candidates = (codesRes.data ?? [])
      .filter((row) => validCode(row.code) && !busy.has(row.code))
      .filter((row) => {
        const state = stateByCode.get(row.code);
        if (!state) return true;
        if (state.skip_day === today) return false;
        return !state.next_allowed_at || Date.parse(state.next_allowed_at) <= now.getTime();
      })
      .sort((a, b) => {
        const sa = stateByCode.get(a.code);
        const sb = stateByCode.get(b.code);
        if (!sa?.last_fetched_at && sb?.last_fetched_at) return -1;
        if (sa?.last_fetched_at && !sb?.last_fetched_at) return 1;
        return (sortByActivity.get(b.activity_id) ?? 0) - (sortByActivity.get(a.activity_id) ?? 0);
      })
      .slice(0, 5);

    if (!candidates.length) return json({ blockId: null, codes: [], pausedUntil: null });

    const picked = candidates.map((row) => row.code);
    const { data: block, error: blockError } = await supabase.from('323_commu_task').insert({
      codes: picked,
      owner_token: token,
      expires_at: new Date(now.getTime() + 3 * 60000).toISOString(),
    }).select('id').single();
    if (blockError) throw blockError;
    await supabase.from('521_others_heartbeat').update({ active_block: block.id }).eq('token', token);
    return json({
      blockId: block.id,
      codes: candidates.map((row) => ({ code: row.code, activityId: row.activity_id, label: row.label })),
      pausedUntil: null,
    });
  } catch (error) {
    return json({ error: String(error) }, 500);
  }
});
