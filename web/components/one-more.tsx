"use client";
import { useEffect, useRef, useState } from "react";
import { calm } from "@/lib/pane";
import { asset } from "@/lib/site";
import { type Rider, RIDERS } from "./answers";

const NUMBER = ["", "one", "two", "three", "four", "five", "six"], LEAST = 2, MOST = 6;
/** The cabin paints at dusk, as in the footer. */
const CABINS: { paint: string; low: string; rider: Rider }[] = [
  { paint: "#b8432f", low: "#6a2440", rider: "man" }, { paint: "#4558ab", low: "#2a2c62", rider: "cat" }, { paint: "#b8843f", low: "#6e4545", rider: "hat" },
  { paint: "#3f6f6b", low: "#22405a", rider: "kid" }, { paint: "#6c52a8", low: "#3a2b6b", rider: "man" }, { paint: "#a8445c", low: "#5c2348", rider: "hat" },
];
/** Where the cabins come to rest in the heap: left and width in percent, height above the ground in points, and tilt. */
const HEAP = [[3, 8, -4], [49, 4, 5], [25, 76, -8], [52, 96, 10], [5, 136, 7], [32, 176, -5]];
const FALL = "transition-[left,width,translate,rotate,opacity] duration-[620ms] ease-spring";

const KINDS = [
  { name: "Tiling", says: "Everyone gets a smaller share.", like: "AeroSpace, yabai, Amethyst" },
  { name: "Sash", says: "Same room for all. The row just slides.", like: "Free and open source" },
  { name: "Snapping", says: "They pile up until you place them.", like: "Rectangle, Magnet, macOS tiling" },
] as const;

/** The same cabins on three lines, one for each kind of window manager. Move the pointer across to open more of them, or click for one more. */
export function OneMore() {
  const row = useRef<HTMLDivElement>(null), [n, setN] = useState(3), hand = useRef(false);
  const more = () => setN(v => (v >= MOST ? LEAST : v + 1));
  useEffect(() => {
    if (calm()) { setN(5); return; }
    let timer = 0;
    const seen = new IntersectionObserver(([e]) => { clearInterval(timer); if (e.isIntersecting) timer = window.setInterval(() => { if (!hand.current) more(); }, 1900); }, { threshold: 0.35 });
    seen.observe(row.current!);
    return () => { clearInterval(timer); seen.disconnect(); };
  }, []);
  const move = (e: React.PointerEvent) => { if (e.pointerType !== "mouse") return; hand.current = true; const b = row.current!.getBoundingClientRect(); setN(Math.min(MOST, Math.max(LEAST, LEAST + Math.floor(((e.clientX - b.left) / b.width) * (MOST - LEAST + 1))))); };

  return (
    <div onPointerLeave={() => { hand.current = false; }}>
      <h2 className="title-section">Now open <em className="inline-grid justify-items-start [&>*]:col-start-1 [&>*]:row-start-1">{NUMBER.slice(LEAST).map((w, i) => <span key={w} aria-hidden={i + LEAST !== n} className={`transition-[opacity,transform] duration-300 ease-out ${i + LEAST === n ? "" : i + LEAST < n ? "-translate-y-3 opacity-0" : "translate-y-3 opacity-0"}`}>{w}</span>)}</em></h2>
      <div ref={row} onPointerMove={move} onClick={e => { if ((e.nativeEvent as PointerEvent).pointerType !== "mouse") more(); }} className="mx-auto mt-10 grid w-[min(1240px,100%-24px)] gap-x-5 gap-y-10 md:mt-12 md:grid-cols-[1fr_1.62fr_1fr]">
        {KINDS.map(({ name, says, like }) => {
          const us = name === "Sash";
          return (
            <figure key={name} className={us ? "max-md:-order-1" : ""}>
              <div aria-hidden className={`relative isolate h-[clamp(300px,29vw,380px)] overflow-hidden rounded-[24px] bg-linear-to-b from-[#1b1a48] via-[#6d4486] via-55% to-[#ff9d72] [contain:strict] ${us ? "shadow-[0_0_0_4px_var(--color-accent),0_30px_60px_-28px_rgb(24_34_56/.6)]" : ""}`}>
                <Clouds art="mid" className={`bottom-[-26%] h-[78%] ${us ? "" : "bg-[position:-600px_0]"}`} />
                <svg className="absolute inset-x-0 top-[52px] h-4 w-full" fill="none"><line x1="0" y1="8" x2="100%" y2="8" stroke="#2a2140" strokeWidth="4.4" /><line x1="0" y1="7.4" x2="100%" y2="7.4" stroke="#8a92c0" strokeWidth="1.3" /></svg>
                {name === "Snapping" ? CABINS.map((c, i) => {
                  const on = i < n, [x, up, tilt] = HEAP[i];
                  return <span key={i} className={`absolute bottom-3 ${FALL} ${on ? "" : "opacity-0"}`} style={{ left: `${x}%`, width: "45%", zIndex: i, translate: `0 ${on ? -up : -400}px`, rotate: `${on ? tilt : tilt * -2}deg` }}><Body {...c} tall={102} /></span>;
                }) : (
                  <div className={`absolute inset-0 transition-transform duration-[720ms] ease-out`} style={us ? { transform: `translateX(${-Math.max(0, n * 36 + 2 - 100)}%)` } : undefined}>
                    {CABINS.map((c, i) => {
                      const on = i < n, w = us ? 34 : (98 - 2 * Math.max(n, i + 1)) / Math.max(n, i + 1), x = 2 + i * (w + 2);
                      return <span key={i} className={`absolute top-[52px] ${FALL} ${on ? "" : "opacity-0"}`} style={{ left: `${x}%`, width: `${w}%`, translate: on ? "0 0" : "0 260px" }}><Hanger /><Body {...c} tall={us ? 138 : 128} squeeze={!us} /></span>;
                    })}
                  </div>
                )}
                <Clouds art="front" className="z-10 bottom-[-17%] h-[34%]" />
              </div>
              <figcaption className="mt-5">
                <b className="block font-display text-[29px] leading-tight font-normal tracking-[-0.02em] text-ink">{name}</b>
                <span className="mt-1 block text-[17px] text-ink">{says}</span>
                <span className="block text-[15px] text-quiet">{like}</span>
              </figcaption>
            </figure>
          );
        })}
      </div>
    </div>
  );
}

const Clouds = ({ art, className }: { art: string; className: string }) => <span className={`pointer-events-none absolute inset-x-0 bg-[length:auto_100%] bg-repeat-x ${className}`} style={{ backgroundImage: `url(${asset(`/scene/dusk-${art}.webp`)})` }} />;

const Hanger = () => (
  <svg viewBox="0 0 60 48" width="60" height="48" className="relative left-1/2 block -translate-x-1/2" fill="none" strokeLinecap="round">
    {[["#2a2140", 8], ["#6b6f96", 4], ["#b9c2e4", 1.2]].map(([c, w]) => <path key={c} d="M30 12v18M30 28 17 50M30 28l13 22" stroke={c as string} strokeWidth={w} />)}
    <rect x="17" y="4" width="26" height="11" rx="4.5" fill="#4a4c73" stroke="#2a2140" strokeWidth="2.2" />{[23, 37].map(x => <circle key={x} cx={x} cy="6" r="4.8" fill="#7f84ae" stroke="#2a2140" strokeWidth="2.2" />)}
  </svg>
);

/** A cabin that takes the width it is given. When it is squeezed, so is whoever sits in it. */
const Body = ({ paint, low, rider, tall, squeeze = false }: { paint: string; low: string; rider: Rider; tall: number; squeeze?: boolean }) => (
  <span className="relative -mt-0.5 block" style={{ height: tall }}>
    <span className="absolute inset-0 flex flex-col overflow-hidden rounded-[15px_15px_24px_24px] border-[3px] border-[#2a2140]" style={{ background: low }}>
      <span className="flex h-[23px] shrink-0 items-center gap-[3.5px] overflow-hidden border-b-2 border-[#2a2140]/70 pl-2 shadow-[inset_0_2px_0_rgb(255_255_255/.25)]" style={{ background: paint }}>{["#ff6259", "#ffc130", "#33cc4b"].map(c => <i key={c} className="size-[8px] shrink-0 rounded-full border-[1.4px] border-[#2a2140]" style={{ background: c }} />)}</span>
      <span className="block grow bg-[#a98aa6] p-[8px]">
        <span className="relative block h-full overflow-hidden rounded-[8px] border-[2.4px] border-[#2a2140] bg-linear-to-b from-[#ffb65c] via-[#ffd98e] via-60% to-[#ffefc2]">
          <svg viewBox="-24 -40 48 40" preserveAspectRatio={squeeze ? "none" : "xMidYMax meet"} className="absolute inset-x-[8%] bottom-0 h-[86%] w-[84%]" style={{ fill: "#7a3b2e", "--hair": "#5e2b25" } as React.CSSProperties}>{RIDERS[rider]}</svg>
          <span className="absolute inset-0 bg-[linear-gradient(115deg,transparent_38%,rgb(255_255_255/.22)_38%_50%,transparent_50%)]" />
        </span>
      </span>
      <span className="block h-[15px] shrink-0 border-t-2 border-[#2a2140]/60" />
    </span>
  </span>
);
