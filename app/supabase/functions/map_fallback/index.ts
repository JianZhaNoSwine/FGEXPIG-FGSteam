import { computeStats, dayKeyUtc, json, nextAllowed, serviceClient, validCode } from '../_shared/map.ts';

const API = 'https://api2.fallguysdb.info/api/creative/';

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  const supabase = serviceClient();
  const now = new Date();
  const today = dayKeyUtc(now);
  await supabase.from('324_commu_client').update({ last_run_at: now.toISOString(), status: 'running' }).eq('id', true);
  try {
    const [codesRes, stateRes] = await Promise.all([
      supabase.from('241_library_codes').select('code,activity_id,label').limit(1000),
      supabase.from('322_commu_ban').select('code,last_fetched_at,next_allowed_at,skip_day').limit(1000),
    ]);
    if (codesRes.error) throw codesRes.error;
    const stateByCode = new Map((stateRes.data ?? []).map((row) => [row.code, row]));
    const candidates = (codesRes.data ?? [])
      .filter((row) => validCode(row.code))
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
        return 0;
      })
      .slice(0, 5);

    let updated = 0;
    for (let index = 0; index < candidates.length; index++) {
      const row = candidates[index];
      const code = validCode(row.code);
      const response = await fetch(`${API}${code}.json`, { headers: { 'Cache-Control': 'no-store' } });
      if (response.status === 404) {
        await supabase.from('322_commu_ban').upsert({ code, skip_day: today, next_allowed_at: new Date(Date.now() + 12 * 3600000).toISOString(), updated_at: new Date().toISOString() });
      } else if (response.ok) {
        const payload = await response.json();
        const level = payload?.data?.level ?? {};
        const stats = payload?.data?.snapshot?.stats ?? {};
        const plays = Math.max(0, Math.round(Number(level.play_count) || 0));
        const likes = Math.max(0, Math.round(Number(stats.likes) || 0));
        const dislikes = Math.max(0, Math.round(Number(stats.dislikes) || 0));
        const publishedRaw = String(payload?.data?.snapshot?.version_metadata?.last_modified_date ?? '');
        const publishedMs = Date.parse(publishedRaw);
        const published = Number.isFinite(publishedMs) && publishedMs > 0 ? new Date(publishedMs).toISOString() : null;
        const derived = computeStats(plays, likes, dislikes);
        const stamp = new Date().toISOString();
        await supabase.from('321_commu_maps').upsert({ code, activity_id: row.activity_id, label: row.label, plays, likes, dislikes, published, like_rate: derived.likeRate, like_ratio: derived.likeRatio, score: derived.score, refreshed_day: today, fetched_at: stamp, source: 'fallback' });
        await supabase.from('322_commu_ban').upsert({ code, last_fetched_at: stamp, next_allowed_at: nextAllowed(published, plays), skip_day: null, updated_at: stamp });
        updated++;
      } else {
        throw new Error(`HTTP ${response.status}`);
      }
      if (index < candidates.length - 1) {
        await new Promise((resolve) => setTimeout(resolve, 8000 + Math.floor(Math.random() * 4000)));
      }
    }
    await supabase.from('324_commu_client').update({ last_success_at: new Date().toISOString(), status: 'ok', error: null }).eq('id', true);
    return json({ ok: true, updated, total: candidates.length });
  } catch (error) {
    await supabase.from('324_commu_client').update({ status: 'error', error: String(error) }).eq('id', true);
    return json({ error: String(error) }, 500);
  }
});
