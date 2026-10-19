import React from 'react';
import {AbsoluteFill, interpolate, useCurrentFrame} from 'remotion';
import {C, mono, sans} from '../theme';

// v0.2 edge scene: a clean request and an attack cross HAProxy, Coraza answers, Suricata watches both legs.
type N = {id: string; x: number; y: number; w: number; label: string; sub: string; color: string; at: number};
const nodes: N[] = [
  {id: 'cl', x: 170, y: 420, w: 220, label: 'client', sub: 'TLS 8443', color: C.dim, at: 0},
  {id: 'at', x: 170, y: 700, w: 220, label: 'attacker', sub: '192.0.2.0/24', color: C.red, at: 70},
  {id: 'hp', x: 640, y: 560, w: 260, label: 'HAProxy', sub: 'trace id, rate limit', color: C.orange, at: 12},
  {id: 'cz', x: 1060, y: 330, w: 260, label: 'Coraza + CRS', sub: 'verdict over SPOE', color: C.teal, at: 30},
  {id: 'sf', x: 1400, y: 560, w: 250, label: 'storefront', sub: 'trace id = request id', color: C.blue, at: 48},
  {id: 'su', x: 640, y: 860, w: 260, label: 'Suricata', sub: 'both legs, same netns', color: C.green, at: 150},
  {id: 'al', x: 1400, y: 860, w: 250, label: 'Alloy', sub: 'logs, counters', color: C.teal, at: 215},
  {id: 'am', x: 1740, y: 860, w: 200, label: 'Alert', sub: 'WafAttackBlocked', color: C.red, at: 245},
];
const byId = Object.fromEntries(nodes.map((n) => [n.id, n]));

type E = {a: string; b: string; color: string; at: number; dash?: boolean; label?: string};
const edges: E[] = [
  {a: 'cl', b: 'hp', color: C.blue, at: 20},
  {a: 'hp', b: 'cz', color: C.teal, at: 36, dash: true, label: 'ask'},
  {a: 'hp', b: 'sf', color: C.blue, at: 54},
  {a: 'at', b: 'hp', color: C.red, at: 76},
  {a: 'su', b: 'hp', color: C.green, at: 156, dash: true, label: 'client leg + backend leg'},
  {a: 'hp', b: 'al', color: C.teal, at: 220, dash: true},
  {a: 'al', b: 'am', color: C.red, at: 250},
];

const lerp = (a: number, b: number, t: number) => a + (b - a) * t;
const at2 = (e: E, t: number) => ({x: lerp(byId[e.a].x, byId[e.b].x, t), y: lerp(byId[e.a].y, byId[e.b].y, t)});

export const EdgeArchitecture: React.FC = () => {
  const f = useCurrentFrame();
  const caption =
    f < 66
      ? ['Every request crosses HAProxy first', 'It mints the trace id, rate limits, and asks Coraza for a verdict before the app sees anything.']
      : f < 145
        ? ['An attack is stopped at the edge', 'CRS scores the SQL injection, HAProxy answers 403 with an X-Request-ID. Storefront never sees it.']
        : f < 210
          ? ['Suricata watches both legs', 'It shares the HAProxy network namespace, so it sees the client side and the plain HTTP backend side.']
          : ['Logs and counters become the alert', 'Alloy turns the block into metrics, Alertmanager pages with the attack family and a Logs link.'];
  const fadeIn = interpolate(f, [0, 12], [0, 1], {extrapolateRight: 'clamp'});
  const blockAt = 110;
  const blocked = f >= blockAt;
  const shake = blocked && f < blockAt + 12 ? Math.sin(f * 2.5) * 6 : 0;
  return (
    <AbsoluteFill style={{background: C.bg, opacity: fadeIn}}>
      <div style={{position: 'absolute', left: 90, top: 56}}>
        <div style={{fontFamily: sans, fontSize: 54, fontWeight: 800, color: C.text}}>{caption[0]}</div>
        <div style={{fontFamily: sans, fontSize: 28, color: C.dim, marginTop: 8, maxWidth: 1600}}>{caption[1]}</div>
      </div>
      <svg width={1920} height={1080} style={{position: 'absolute', inset: 0}}>
        {edges.map((e, i) => {
          const p = interpolate(f, [e.at, e.at + 14], [0, 1], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'});
          if (p <= 0) return null;
          const a = byId[e.a];
          const b = byId[e.b];
          const period = 46;
          const attackLeg = e.a === 'at';
          // the attack packet travels to HAProxy, then is stopped at the block frame
          const packets = [0, 1].map((k) => {
            let t = (((f - e.at) / period + k / 2) % 1 + 1) % 1;
            if (attackLeg && blocked) t = Math.min(t, 0.98);
            const q = at2(e, t);
            return <circle key={k} cx={q.x} cy={q.y} r={7} fill={e.color} opacity={attackLeg && blocked ? 0 : p} />;
          });
          return (
            <g key={i} opacity={p}>
              <line x1={a.x} y1={a.y} x2={b.x} y2={b.y} stroke={e.color} strokeOpacity={0.35} strokeWidth={3} strokeDasharray={e.dash ? '10 8' : undefined} />
              {packets}
              {e.label ? (
                <text x={(a.x + b.x) / 2 + (e.a === 'su' ? 14 : 0)} y={(a.y + b.y) / 2 - 14} textAnchor={e.a === 'su' ? 'start' : 'middle'} fontFamily={mono} fontSize={18} fill={C.dim}>{e.label}</text>
              ) : null}
            </g>
          );
        })}
        {blocked ? (
          <g transform={`translate(${300 + shake}, 560)`} opacity={interpolate(f, [blockAt, blockAt + 8], [0, 1], {extrapolateRight: 'clamp'})}>
            <rect width={150} height={52} rx={12} fill={C.red} />
            <text x={75} y={35} textAnchor="middle" fontFamily={mono} fontWeight={600} fontSize={28} fill={C.bg}>403</text>
          </g>
        ) : null}
        {nodes.map((n) => {
          const p = interpolate(f, [n.at, n.at + 12], [0, 1], {extrapolateLeft: 'clamp', extrapolateRight: 'clamp'});
          if (p <= 0) return null;
          const h = 88;
          return (
            <g key={n.id} opacity={p} transform={`translate(${n.x - n.w / 2}, ${n.y - h / 2 + (1 - p) * 14})`}>
              <rect width={n.w} height={h} rx={16} fill={C.panel} stroke={n.color} strokeWidth={2.5} />
              <text x={n.w / 2} y={40} textAnchor="middle" fontFamily={sans} fontWeight={600} fontSize={28} fill={C.text}>{n.label}</text>
              <text x={n.w / 2} y={68} textAnchor="middle" fontFamily={mono} fontSize={16} fill={C.dim}>{n.sub}</text>
            </g>
          );
        })}
      </svg>
    </AbsoluteFill>
  );
};
