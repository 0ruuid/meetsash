"use client";
import { useEffect, useRef, useState } from "react";
import { before, facts, now, typing } from "@/content/speed";
import { calm } from "@/lib/pane";
import { RIDERS } from "./answers";
import { Clouds, Wire } from "./cabin";

const TALL = 250, LIGHTS = ["#ff6259", "#ffc130", "#33cc4b"];
const SIDES = [{ name: `Sash ${before}`, ms: typing.before }, { name: `Sash ${now}`, ms: typing.now }];

/** Before on the left, now on the right. Each window is as tall as the wait, and rises at the speed that was measured. */
export function Speed() {
  const box = useRef<HTMLDivElement>(null), [full, setFull] = useState(true);
  const play = () => { if (calm()) return; setFull(false); setTimeout(() => setFull(true), 450); };
  useEffect(() => {
    const seen = new IntersectionObserver(([e]) => { if (e.isIntersecting) { seen.disconnect(); play(); } }, { threshold: 0.6 });
    seen.observe(box.current!);
    return () => seen.disconnect();
  }, []);

  return (
    <div className="mx-auto w-[min(900px,100%-40px)]">
      <div ref={box} onPointerEnter={e => e.pointerType === "mouse" && play()} onClick={play} className="relative isolate h-[440px] overflow-hidden rounded-[24px] bg-linear-to-b from-[#2343a6] via-[#3f6dd0] via-55% to-[#9dc0f0] text-white [contain:strict]">
        <Clouds scene="day" art="mid" className="-z-10 top-[348px] h-[180px]" />
        <Wire className="top-[360px]" />
        <div className="absolute inset-x-0 top-0 mx-auto grid h-[368px] w-[min(520px,100%-32px)] grid-cols-2 items-end gap-x-[clamp(20px,6vw,72px)]">
          {SIDES.map(({ name, ms }, i) => (
            <div key={name}>
              <p className="mb-3 font-display text-[clamp(42px,6vw,60px)] leading-none tracking-[-0.035em] whitespace-nowrap">{ms} ms</p>
              <span aria-hidden className="mx-auto block w-full max-w-[170px] overflow-hidden" style={{ height: (ms / typing.before) * TALL }}>
                <span className={`flex h-full flex-col overflow-hidden border-[3px] border-b-0 border-[#2a2140] ${i ? "rounded-t-[7px] bg-accent" : "rounded-t-[16px] bg-[#fdf6e6]"}`} style={{ transform: `translateY(${full ? 0 : 100}%)`, transition: full ? `transform ${ms}ms linear` : "none" }}>
                  {!i && <>
                    <span className="flex h-7 shrink-0 items-center gap-1 border-b-[3px] border-[#2a2140] bg-[#4668b8] pl-3">{LIGHTS.map(c => <i key={c} className="size-[10px] rounded-full border-[1.6px] border-[#2a2140]" style={{ background: c }} />)}</span>
                    <span className="relative m-[10px] mb-3 grow overflow-hidden rounded-[9px] border-[3px] border-[#2a2140] bg-linear-to-b from-[#4c78c9] to-[#d4e5f8]">
                      <svg viewBox="-24 -40 48 40" className="absolute bottom-0 left-1/2 h-[64px] -translate-x-1/2" style={{ fill: "#3a4a86", "--hair": "#2c355f" } as React.CSSProperties}>{RIDERS.man}</svg>
                      <span className="absolute inset-0 bg-[linear-gradient(115deg,transparent_40%,rgb(255_255_255/.22)_40%_52%,transparent_52%)]" />
                    </span>
                  </>}
                </span>
              </span>
            </div>
          ))}
        </div>
        <div className="absolute inset-x-0 top-[384px] mx-auto grid w-[min(520px,100%-32px)] grid-cols-2 gap-x-[clamp(20px,6vw,72px)] text-[18px] font-semibold text-[#2a2140]">{SIDES.map(s => <span key={s.name}>{s.name}</span>)}</div>
      </div>
      <p className="mt-6 text-[15px] text-balance text-quiet">The wait before you can type, played in real time. In apps that answer quickly, middle result of three rounds on one M4 Mac.</p>
      <dl className="mt-12 grid grid-cols-2 gap-x-4 gap-y-8 border-t border-line pt-10 md:grid-cols-4">
        {facts.map(([n, what]) => <div key={what} className="flex flex-col-reverse"><dt className="mt-1.5 text-[16px]">{what}</dt><dd className="font-display text-[clamp(34px,3.6vw,44px)] leading-none tracking-[-0.025em] text-ink">{n}</dd></div>)}
      </dl>
    </div>
  );
}
