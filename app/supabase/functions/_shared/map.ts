import { createClient } from 'jsr:@supabase/supabase-js@2';

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json; charset=utf-8' },
  });
}

export function serviceClient() {
  const url = Deno.env.get('SUPABASE_URL') ?? '';
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!url || !key) throw new Error('missing service credentials');
  return createClient(url, key, { auth: { persistSession: false } });
}

export async function ipHash(req: Request): Promise<string> {
  const forwarded = req.headers.get('x-forwarded-for') ?? req.headers.get('x-real-ip') ?? '';
  const ip = forwarded.split(',')[0]?.trim() || 'unknown';
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(ip));
  return Array.from(new Uint8Array(bytes)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

export function dayKeyUtc(date = new Date()): string {
  const y = date.getUTCFullYear();
  const m = date.getUTCMonth() + 1;
  const d = date.getUTCDate();
  return `${y}-${m}-${d}`;
}

export function validCode(code: unknown): string {
  const text = String(code ?? '').trim().toUpperCase();
  return /^[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}$/.test(text) ? text : '';
}

export function nonNegativeInt(value: unknown): number | null {
  const num = Number(value);
  if (!Number.isFinite(num) || num < 0) return null;
  return Math.round(num);
}

export function computeStats(plays: number, likes: number, dislikes: number) {
  const p = Math.max(0, plays);
  const l = Math.max(0, likes);
  const d = Math.max(0, dislikes);
  const likeRate = p > 0 ? l / p : 0;
  const likeRatio = d > 0 ? l / d : l > 0 ? -1 : 0;
  let tier = 6;
  if (likeRate < 0.05) tier = 0.75;
  else if (likeRate < 0.10) tier = 1;
  else if (likeRate < 0.15) tier = 1.5;
  else if (likeRate < 0.20) tier = 2.25;
  else if (likeRate < 0.25) tier = 3.25;
  else if (likeRate < 0.30) tier = 4.5;
  const ratio = d > 0 ? Math.min(l / d, 10) : l > 0 ? 10 : 0;
  const score = p > 100 ? Math.round(p * ratio * 10.24 * tier) : 0;
  return { likeRate, likeRatio, score };
}

/// 每张图统一 12 小时刷新；旧客户端「老图 7 天」只是为省调用，本端不再采用。
export function nextAllowed(_published?: string | null, _plays?: number, now = new Date()): string {
  return new Date(now.getTime() + 12 * 3600000).toISOString();
}

export async function readBody(req: Request): Promise<Record<string, unknown>> {
  try {
    const body = await req.json();
    return body && typeof body === 'object' ? body as Record<string, unknown> : {};
  } catch {
    return {};
  }
}
