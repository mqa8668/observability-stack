import type {Clip} from './clips';

// v0.2 footage in public/, recorded from the running edge stack (see ../../README.md). Not committed.
export const edgeClips: Clip[] = [
  {file: 'edge1-attack.mp4', seconds: 9, tag: '1', caption: 'make attack SCENARIO=sqli', sub: 'Twenty payloads, each answered 403 with its own request id.'},
  {file: 'edge2-grafana.mp4', seconds: 11, tag: '2', caption: 'Alert, dashboard, then the log line', sub: 'WafAttackBlocked arrives, the e2t-edge WAF row lights up, Loki shows the CRS rule.'},
];
