"use client";
import { useEffect, useRef, useState } from "react";
import type { ReleaseArt } from "@/content/types";
import { calm } from "@/lib/pane";
import { asset } from "@/lib/site";
import { Clouds } from "./cabin";
import { Glyph, type GlyphName } from "./glyph";

const pic = (n: string) => asset(`/media/new-${n}.webp`);
const SKY = { day: "from-[#2f56b8] via-[#6496e4] via-55% to-[#cfe2f7]", dusk: "from-[#15143c] via-[#6d4486] via-55% to-[#ff9d72]" };
const PANEL = "group/art relative isolate overflow-hidden rounded-[28px] bg-linear-to-b";
const FRAME = "block h-auto max-w-none rounded-[14px] border-[3px] border-[#2a2140] shadow-[0_30px_50px_-22px_rgb(14_12_50/.75)]";

/** The same window by day and at dusk. The line between them follows the pointer, a finger or the arrow keys. */
function DayDusk() {
  const root = useRef<HTMLDivElement>(null), hand = useRef(false), [at, setAt] = useState(50);
  useEffect(() => {
    if (calm()) return;
    let raf = 0, t0 = 0;
    const frame = (t: number) => { t0 ||= t; if (hand.current) return; setAt(50 + Math.sin((t - t0) / 1700) * 24); raf = requestAnimationFrame(frame); };
    const seen = new IntersectionObserver(([e]) => { cancelAnimationFrame(raf); if (e.isIntersecting && !hand.current) raf = requestAnimationFrame(frame); }, { threshold: 0.2 });
    seen.observe(root.current!);
    return () => { cancelAnimationFrame(raf); seen.disconnect(); };
  }, []);
  const side = (time: "day" | "dusk") => (
    <div className={`absolute inset-0 bg-linear-to-b ${SKY[time]}`} style={time === "dusk" ? { clipPath: `inset(0 0 0 ${at}%)` } : undefined}>
      <Clouds scene={time} art="mid" className="-bottom-[18%] h-[62%]" />
      <img src={pic(`layout-${time}`)} alt="" width={1600} height={1200} loading="lazy" draggable={false} className={`${FRAME} absolute top-[9%] left-1/2 w-[min(780px,86%)] -translate-x-1/2`} />
      <Clouds scene={time} art="front" className="-bottom-[20%] h-[34%]" />
    </div>
  );
  return (
    <div ref={root} onPointerMove={e => { hand.current = true; const b = root.current!.getBoundingClientRect(); setAt(Math.max(0, Math.min(100, ((e.clientX - b.left) / b.width) * 100))); }} className={`${PANEL} h-[clamp(300px,46vw,580px)] cursor-ew-resize touch-pan-y has-focus-visible:outline-3 has-focus-visible:outline-offset-4 has-focus-visible:outline-deep`}>
      {side("day")}{side("dusk")}
      <span aria-hidden className="absolute inset-y-0 w-[3px] -translate-x-1/2 bg-white" style={{ left: `${at}%` }}><span className="absolute top-1/2 left-1/2 flex h-11 w-[74px] -translate-1/2 items-center justify-around rounded-full border-[2.6px] border-[#2a2140] bg-white px-2 text-ink">
        <svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round"><circle cx="12" cy="12" r="4.4" fill="#ffc54d" /><path d="M12 2.5v2.2M12 19.300v2.200M2.5 12h2.200M19.3 12h2.200M5.3 5.300l1.5 1.500M17.2 17.200l1.5 1.500M18.7 5.300l-1.5 1.500M6.8 17.200l-1.5 1.5" /></svg><Glyph name="moon" size={18} weight={2} />
      </span></span>
      <input type="range" min={0} max={100} value={Math.round(at)} onChange={e => { hand.current = true; setAt(Number(e.target.value)); }} aria-label="How much of the window is shown by day" className="sr-only" />
    </div>
  );
}

const ICONS: GlyphName[] = ["strip", "widths", "stack", "layouts", "slide", "open", "hand", "back", "float", "keys", "touch", "board", "file", "terminal", "display", "settings", "power", "moon", "window", "search", "download", "book", "safe", "notice"];
const HALF = "h-[clamp(270px,27vw,350px)]";

const ART: Record<ReleaseArt, () => React.ReactNode> = {
  "day-dusk": () => <DayDusk />,
  board: () => <div className={`${PANEL} ${HALF} ${SKY.dusk}`}><Clouds art="mid" className="-bottom-[24%] h-[60%]" /><img src={pic("board")} alt="The Sash board with four cabins, one for each open window" width={1228} height={888} loading="lazy" className={`${FRAME} absolute top-[12%] left-1/2 w-[78%] -translate-x-1/2 transition-transform duration-500 ease-spring group-hover/art:-translate-y-2`} /></div>,
  settings: () => <div className={`${PANEL} ${HALF} ${SKY.day}`}><Clouds scene="day" art="mid" className="-bottom-[24%] h-[60%]" /><img src={pic("settings")} alt="The Gestures page in Settings, with a row of cabins at the top" width={1400} height={1050} loading="lazy" className={`${FRAME} absolute top-[12%] left-1/2 w-[78%] -translate-x-1/2 transition-transform duration-500 ease-spring group-hover/art:-translate-y-2`} /></div>,
  welcome: () => <div className={`${PANEL} ${HALF} ${SKY.day}`}><img src={pic("welcome")} alt="The first screen. It asks for the Accessibility permission above a line of cabins" width={1400} height={1050} loading="lazy" className="absolute top-0 left-0 w-full max-w-none origin-[50%_60%] transition-transform duration-700 ease-out group-hover/art:scale-104" /></div>,
  "mini-map": () => <div className={`${PANEL} ${HALF} ${SKY.day} grid place-items-center`}><Clouds scene="day" art="mid" className="-bottom-[24%] -z-10 h-[74%]" /><img src={pic("minimap")} alt="The mini-map: six windows as cabins, with the second one in focus" width={534} height={134} loading="lazy" className="h-auto w-[84%] max-w-[480px] drop-shadow-[0_22px_24px_rgb(20_20_70/.45)] transition-transform duration-500 ease-spring group-hover/art:scale-104" /></div>,
  icons: () => <div className={`${PANEL} ${HALF} grid place-content-center gap-x-[clamp(14px,2.1vw,30px)] gap-y-[clamp(14px,1.9vw,26px)] bg-white bg-none! shadow-panel [grid-template-columns:repeat(6,auto)]`}>{ICONS.map(n => <span key={n} className="group grid size-[clamp(34px,3.6vw,46px)] place-items-center text-ink transition-transform duration-300 ease-spring hover:scale-125"><Glyph name={n} size={34} weight={1.5} /></span>)}</div>,
  disk: () => (
    <div className={`${PANEL} ${HALF} ${SKY.day}`}>
      <div className="absolute top-0 left-0 aspect-[720/560] w-full @container"><img src={pic("dmg")} alt="The disk window. An arrow points from Sash to the Applications folder" width={1200} height={933} loading="lazy" className="size-full" />
        <img src={asset("/brand/icon-512.png")} alt="" width={112} height={112} loading="lazy" className="absolute top-[36%] left-[18.6%] z-10 w-[15.5%] transition-transform duration-[900ms] ease-out group-hover/art:translate-x-[47.200cqw] group-hover/art:scale-50" />
        <svg viewBox="0 0 72 72" className="absolute top-[35.5%] left-[65.8%] w-[15.5%] transition-transform delay-500 duration-500 ease-spring group-hover/art:scale-108"><path d="M6 20a7 7 0 0 1 7-7h13.500a7 7 0 0 1 5 2.100l3 3.100h24.500a7 7 0 0 1 7 7V53a7 7 0 0 1-7 7H13a7 7 0 0 1-7-7z" fill="#3f6fc4" stroke="#2a2140" strokeWidth="2.6" /><path d="M7.3 27h57.400v26a6 6 0 0 1-6 5.700H13.300a6 6 0 0 1-6-5.700z" fill="#6c9be8" /><path d="m28 51 8-15 8 15M30.5 46.500h11" fill="none" stroke="#fff" strokeWidth="3.2" strokeLinecap="round" strokeLinejoin="round" /></svg>
      </div>
    </div>
  ),
};
export const Art = ({ name }: { name: ReleaseArt }) => ART[name]();
