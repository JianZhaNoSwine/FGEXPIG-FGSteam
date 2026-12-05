import { corsHeaders, ipHash, json, serviceClient } from '../_shared/map.ts';

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'method not allowed' }, 405);
  try {
    const supabase = serviceClient();
    const token = crypto.randomUUID();
    const { error } = await supabase.from('521_others_heartbeat').insert({
      token,
      ip_hash: await ipHash(req),
      heartbeat_at: new Date().toISOString(),
      paused_until: new Date().toISOString(),
    });
    if (error) throw error;
    return json({ token, pausedUntil: new Date().toISOString() });
  } catch (error) {
    return json({ error: String(error) }, 500);
  }
});
