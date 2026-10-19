import React from 'react';
import {AbsoluteFill, Sequence} from 'remotion';
import {EdgeArchitecture} from './scenes/EdgeArchitecture';
import {Footage} from './scenes/Footage';
import {Outro} from './scenes/Outro';
import {edgeClips} from './edgeClips';
import {FPS} from './theme';

export const EDGE_ARCH = 300;
export const EDGE_OUTRO = 4 * FPS;
export const edgeTotal = () => EDGE_ARCH + edgeClips.reduce((s, c) => s + c.seconds * FPS, 0) + EDGE_OUTRO;

// Standalone v0.2 cut: the edge animation, the recorded footage, the outro.
export const EdgeVideo: React.FC = () => {
  let at = 0;
  const seq: React.ReactNode[] = [];
  seq.push(<Sequence key="a" from={at} durationInFrames={EDGE_ARCH}><EdgeArchitecture /></Sequence>);
  at += EDGE_ARCH;
  edgeClips.forEach((c, i) => {
    const d = c.seconds * FPS;
    seq.push(<Sequence key={`c${i}`} from={at} durationInFrames={d}><Footage clip={c} /></Sequence>);
    at += d;
  });
  seq.push(<Sequence key="o" from={at} durationInFrames={EDGE_OUTRO}><Outro /></Sequence>);
  return <AbsoluteFill>{seq}</AbsoluteFill>;
};
