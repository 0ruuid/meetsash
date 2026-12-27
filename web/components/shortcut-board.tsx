"use client";
import { useDeferredValue, useEffect, useMemo, useRef, useState } from "react";
import { type Line, NAMES, play, spots, start } from "@/lib/line";
import { calm } from "@/lib/pane";
import { ACTIONS, SECTIONS, STYLES, code, keysOf, spoken, type Mod, type StyleId } from "@/lib/shortcuts";
import { Body, CABINS, Clouds, Hanger, Wire } from "./cabin";
import { Glyph } from "./glyph";
import { Keys } from "./keys";

// A US Mac keyboard: [code, label, width in quarter keys].
const letters = (s: string): [string, string, number][] => [...s].map(c => [`Key${c}`, c, 4]);
const ROWS: [string, string, number][][] = [
  [["Backquote", "`", 4], ...[..."1234567890"].map(d => [`Digit${d}`, d, 4] as [string, string, number]), ["Minus", "-", 4], ["Equal", "=", 4], ["Backspace", "delete", 6]],
  [["Tab", "tab", 6], ...letters("QWERTYUIOP"), ["BracketLeft", "[", 4], ["BracketRight", "]", 4], ["Backslash", "\\", 4]],
  [["CapsLock", "caps", 7], ...letters("ASDFGHJKL"), ["Semicolon", ";", 4], ["Quote", "'", 4], ["Enter", "return", 7]],
  [["ShiftLeft", "⇧", 9], ...letters("ZXCVBNM"), ["Comma", ",", 4], ["Period", ".", 4], ["Slash", "/", 4], ["ShiftRight", "⇧", 9]],
  [["Fn", "fn", 4], ["ControlLeft", "⌃", 4], ["AltLeft", "⌥", 4], ["MetaLeft", "⌘", 5], ["Space", "", 20], ["MetaRight", "⌘", 5], ["AltRight", "⌥", 4], ["ArrowLeft", "←", 4], ["Arrows", "", 4], ["ArrowRight", "→", 4]],
];
const MODS: Record<Mod, string> = { ctrl: "ControlLeft", alt: "AltLeft", shift: "ShiftLeft", cmd: "MetaLeft" };
/** What it plays by itself until someone takes over. */
const TOUR = ["focus-right", "focus-right", "cycle-width", "stack", "tabs", "unstack", "move-left", "float", "float", "layout-2+1", "layout-6", "layout-strip", "match-widths", "jump-9", "focus-first"];
/** Things you do with the pointer. `as` is the action that looks the same. */
const HAND: { id: string; as: string; title: string; how: React.ReactNode }[] = [
  { id: "hand-scroll", as: "slide", title: "Slide the row", how: <><Keys keys={["alt"]} /> and two fingers</> },
  { id: "hand-wheel", as: "focus-right", title: "One column at a time", how: <><Keys keys={["alt"]} /> and a mouse wheel</> },
  { id: "hand-title", as: "move-right", title: "Reorder", how: "Drag a title bar" },
  { id: "hand-edge", as: "cycle-width", title: "Any width you like", how: "Drag a window edge" },
];

function Keyboard({ lit, down, used, pick }: { lit: Set<string>; down: Set<string>; used: Set<string>; pick: (code: string) => void }) {
  const look = (c: string) => `grid place-items-center border-[max(1.2px,.22cqw)] border-[#2a2140] transition-[background-color,color,translate,box-shadow] duration-150 ${down.has(c) ? "translate-y-[.45cqw] shadow-none" : "shadow-[0_.45cqw_0_#2a2140]"} ${lit.has(c) ? "bg-deep text-white" : down.has(c) ? "bg-[#ffc54d] text-[#2a2140]" : used.has(c) ? "bg-[#fdf6e6] text-[#2a2140]" : "bg-[#d5daec] text-[#6b6f96]"} ${used.has(c) ? "cursor-pointer hover:translate-y-[.2cqw] hover:bg-[#ffe3a6] hover:text-[#2a2140]" : ""}`;
  const round = "rounded-[min(8px,1.1cqw)]";
  return (
    <div aria-hidden className="@container rounded-[0_0_30px_30px] border-[3px] border-t-0 border-[#2a2140] bg-linear-to-b from-[#7d83b4] to-[#a9aed3] px-[2.2%] pt-[1.8%] pb-[2.6%] shadow-[0_34px_50px_-30px_rgb(24_24_70/.7)] select-none">
      <div className="grid gap-[1.25cqw] text-[clamp(9px,2.05cqw,16px)] leading-none font-semibold">
        {ROWS.map((row, r) => (
          <div key={r} className="grid grid-cols-[repeat(58,1fr)] [--gap:1.1cqw]">
            {row.map(([c, label, w]) => c === "Arrows" ? (
              <span key={c} className="mx-[calc(var(--gap)/2)] grid gap-[.5cqw]" style={{ gridColumn: `span ${w}` }}>{(["ArrowUp", "ArrowDown"] as const).map(k => <span key={k} onClick={() => pick(k)} className={`rounded-[min(5px,.7cqw)] text-[.72em] ${look(k)}`}>{k === "ArrowUp" ? "↑" : "↓"}</span>)}</span>
            ) : (
              <span key={c} onClick={() => pick(c)} className={`mx-[calc(var(--gap)/2)] h-[5.4cqw] ${round} ${look(c)} ${label.length > 1 ? "text-[0.72em] max-sm:text-transparent!" : ""}`} style={{ gridColumn: `span ${w}` }}>{label}</span>
            ))}
          </div>
        ))}
      </div>
    </div>
  );
}

const MOVE = "transition-[left,top,width,height,opacity] duration-[560ms] ease-spring";
/** The Mac's screen: nine cabins that do what the shortcut does. */
function Screen({ line, title, keys }: { line: Line; title: string; keys: React.ReactNode }) {
  const root = useRef<HTMLDivElement>(null), before = useRef(line), places = spots(line);
  // Cabins swing a little when the row slides under them.
  useEffect(() => {
    const far = line.scroll - before.current.scroll, by = Math.max(-1, Math.min(1, far)) || (line.on !== before.current.on ? 0.25 : 0); before.current = line;
    if (calm() || !by) return;
    root.current!.querySelectorAll<HTMLElement>("[data-swing]").forEach((el, i) => el.animate([{ rotate: "0deg" }, { rotate: `${by * 5}deg`, offset: 0.22 }, { rotate: `${by * -2.6}deg`, offset: 0.5 }, { rotate: `${by}deg`, offset: 0.76 }, { rotate: "0deg" }], { duration: 1300, delay: i * 22, easing: "ease-in-out" }));
  }, [line]);
  return (
    <div className="relative rounded-[26px_26px_0_0] border-[3px] border-[#2a2140] bg-[#15131f] p-[10px] pb-[12px]">
      <div ref={root} aria-hidden className="relative isolate h-[clamp(250px,23vw,340px)] overflow-hidden rounded-[14px] bg-linear-to-b from-[#2f56b8] via-[#6496e4] via-55% to-[#cfe2f7] [contain:strict]">
        <Clouds scene="day" art="mid" className="bottom-[-34%] h-[76%] transition-[background-position] duration-[900ms] ease-out" style={{ backgroundPositionX: -line.scroll * 60 }} />
        <Wire className="top-[14px]" />
        <div className="absolute inset-x-1 top-[14px] bottom-[58px]">
          {places.map((s, i) => {
            const c = CABINS[i % CABINS.length], on = line.on === i;
            if (!s) return <span key={i} className={`absolute top-[46px] h-[60%] w-1/4 opacity-0 ${MOVE}`} style={{ left: "125%" }} />;
            
            return (
              <span key={i} className={`absolute ${MOVE} ${s.hidden ? "opacity-0" : ""}`} style={{ left: `${s.x * 100}%`, width: `${s.w * 100}%`, top: `calc(44px + (100% - 44px) * ${s.y})`, height: `calc((100% - 44px) * ${s.h})`, zIndex: s.z }}>
                <span data-swing="" className="absolute inset-x-[4px] inset-y-0 origin-[50%_-36px]">
                  <span className={`absolute inset-x-0 -top-[44px] transition-opacity duration-300 ${s.kind === "hang" || s.kind === "grid" ? "" : "opacity-0"}`}><Hanger /></span>
                  <span className={`absolute inset-x-0 -top-[7px] flex justify-around px-[18%] transition-opacity duration-300 ${s.kind === "under" ? "" : "opacity-0"}`}>{[0, 1].map(k => <i key={k} className="h-[10px] w-[9px] border-x-[2.6px] border-[#2a2140] bg-[#6b6f96]" />)}</span>
                  <Balloons className={`transition-[opacity,scale] duration-500 ease-spring ${s.kind === "float" ? "" : "scale-50 opacity-0"}`} />
                  <span className={`absolute inset-0 bottom-[7px] rounded-[17px_17px_26px_26px] transition-shadow duration-300 ${on ? "shadow-[0_0_0_4px_var(--color-accent),0_18px_26px_-12px_rgb(24_24_70/.6)]" : "shadow-[0_16px_22px_-14px_rgb(24_24_70/.55)]"}`}><Body {...c} day name={NAMES[i]} tabs={s.tabs?.map(w => NAMES[w])} /></span>
                </span>
              </span>
            );
          })}
        </div>
        <Clouds scene="day" art="front" className="bottom-[-14%] z-10 h-[34%] transition-[background-position] duration-[900ms] ease-out" style={{ backgroundPositionX: -line.scroll * 150 - 300 }} />
        <span className="absolute inset-x-0 bottom-3 z-20 flex justify-center px-3"><span className="flex min-w-0 items-center gap-3 rounded-full border-[2.4px] border-[#2a2140] bg-white py-1.5 pr-2.5 pl-4 text-[15px] font-semibold text-ink"><span className="truncate">{title}</span><span className="flex shrink-0 items-center gap-1.5 text-[14px] font-medium">{keys}</span></span></span>
      </div>
    </div>
  );
}
const Balloons = ({ className }: { className: string }) => (
  <svg viewBox="0 0 80 74" width="80" height="74" className={`absolute -top-[66px] left-1/2 origin-bottom -translate-x-1/2 ${className}`} fill="none" stroke="#2a2140" strokeWidth="2.4" strokeLinejoin="round">
    <path d="M26 40 38 72M54 36 42 72" strokeWidth="1.8" /><path d="M26 6c10 0 16 7 16 16 0 9-9 17-16 19-7-2-16-10-16-19C10 13 16 6 26 6z" fill="#f2452d" /><path d="M55 2c10 0 16 7 16 16 0 9-9 17-16 19-7-2-16-10-16-19 0-9 6-16 16-16z" fill="#ffc54d" /><path d="M17 18c1-4 4-6 7-7M46 14c1-4 4-6 7-7" stroke="#fff" strokeLinecap="round" />
  </svg>
);

export function ShortcutBoard() {
  const [style, setStyle] = useState<StyleId>("arrows"), [now, setNow] = useState("focus-right"), [line, setLine] = useState<Line>(() => start()), [text, setText] = useState(""), [held, setHeld] = useState<Set<string>>(new Set()), [push, setPush] = useState(false), [said, setSaid] = useState("");
  const query = useDeferredValue(text.trim().toLowerCase()), root = useRef<HTMLDivElement>(null), state = useRef(line), timers = useRef<number[]>([]), quiet = useRef(0), wait = useRef(0);

  const rows = useMemo(() => ACTIONS.map(a => { const c = a.chord(style), keys = keysOf(c); return { ...a, keys, codes: [...c.mods.map(m => MODS[m]), code(c.key)], find: `${a.title} ${a.section} ${a.id} ${spoken(keys)}`.toLowerCase() }; }), [style]);
  const shown = rows.filter(r => query.split(/\s+/).every(w => r.find.includes(w))), used = useMemo(() => new Set(rows.flatMap(r => r.codes)), [rows]);
  const hand = HAND.find(h => h.id === now), row = rows.find(r => r.id === now), lit = useMemo(() => new Set(row?.codes ?? (now === "hand-scroll" || now === "hand-wheel" ? ["AltLeft"] : [])), [row, now]);
  const about = STYLES.find(s => s.id === style)!;

  /** Presses the keys and plays the action. When there is nothing to do it on, a fitting row comes first. */
  const run = (id: string, mine = true) => {
    if (mine) { quiet.current = performance.now() + 14000; setSaid(HAND.find(h => h.id === id)?.title ?? ACTIONS.find(a => a.id === id)!.title); }
    timers.current.forEach(clearTimeout); timers.current = [];
    const steps = play(state.current, HAND.find(h => h.id === id)?.as ?? id), show = (l: Line) => { state.current = l; setLine(l); };
    const last = () => { setPush(true); show(steps.at(-1)!); timers.current.push(window.setTimeout(() => setPush(false), 260)); };
    setNow(id);
    if (steps.length > 1) { show(steps[0]); timers.current.push(window.setTimeout(last, calm() ? 0 : 620)); } else last();
  };
  const latest = useRef(run); useEffect(() => { latest.current = run; });
  /** A key plays the shortcuts that use it, one after another. */
  const pick = (c: string) => { const uses = rows.filter(r => r.codes.at(-1) === c || (Object.values(MODS).includes(c) && r.codes.includes(c))); if (uses.length) run(uses[(uses.findIndex(r => r.id === now) + 1) % uses.length].id); };

  useEffect(() => {
    const on = timers.current; let timer = 0, at = 0;
    if (calm()) return;
    const seen = new IntersectionObserver(([e]) => { clearInterval(timer); if (e.isIntersecting) timer = window.setInterval(() => { if (performance.now() > quiet.current && !document.hidden) latest.current(TOUR[at++ % TOUR.length], false); }, 2300); }, { threshold: 0.4 });
    seen.observe(root.current!);
    return () => { clearInterval(timer); seen.disconnect(); on.forEach(clearTimeout); };
  }, []);
  useEffect(() => {
    const press = (e: KeyboardEvent) => {
      const typing = e.target instanceof HTMLInputElement && !e.ctrlKey && !e.altKey && !e.metaKey;
      if (typing) return;
      setHeld(h => h.has(e.code) ? h : new Set(h).add(e.code));
      const mods = [e.ctrlKey && "ctrl", e.altKey && "alt", e.shiftKey && "shift", e.metaKey && "cmd"].filter(Boolean).join();
      const hit = mods && ACTIONS.find(a => { const c = a.chord(style); return c.mods.join() === mods && code(c.key) === e.code; });
      if (hit) { e.preventDefault(); latest.current(hit.id); }
    };
    // macOS sends no key-up for keys released while Command is down, so letting go of Command clears them all.
    const up = (e: KeyboardEvent) => setHeld(h => { if (e.code.startsWith("Meta")) return new Set(); const n = new Set(h); n.delete(e.code); return n; });
    const clear = () => setHeld(new Set());
    addEventListener("keydown", press); addEventListener("keyup", up); addEventListener("blur", clear);
    return () => { removeEventListener("keydown", press); removeEventListener("keyup", up); removeEventListener("blur", clear); };
  }, [style]);

  /** Pointing at a row plays it, unless the pointer is only passing by. */
  const listen = (id: string) => ({
    onPointerEnter: (e: React.PointerEvent) => { if (e.pointerType !== "mouse") return; clearTimeout(wait.current); quiet.current = performance.now() + 14000; wait.current = window.setTimeout(() => run(id), 140); },
    onPointerLeave: () => clearTimeout(wait.current), onFocus: (e: React.FocusEvent) => { if (e.target.matches(":focus-visible")) run(id); }, onClick: () => { clearTimeout(wait.current); run(id); },
  });
  const item = (on: boolean) => `flex w-full items-center justify-between gap-4 rounded-full px-3 py-2 text-left text-[16px] transition-colors duration-150 ${on ? "bg-tint text-ink" : "text-body"}`;
  const jumps = shown.filter(r => r.id.startsWith("jump-"));

  return (
    <div>
      <p role="status" className="sr-only">{said}</p>

      {/* The screen stays while the list goes by underneath, so you can always see what a shortcut does. */}
      <div ref={root} className="sticky top-[84px] z-10 mx-auto mt-8 max-w-[880px] before:absolute before:-inset-x-5 before:-top-[90px] before:bottom-6 lg:before:-inset-x-[70px] before:-z-10 before:bg-page">
        <Screen line={line} title={hand?.title ?? row!.title} keys={hand ? hand.how : <Keys keys={row!.keys} />} />
      </div>
      <div className="relative z-[5] mx-auto max-w-[880px]"><Keyboard lit={lit} down={push ? new Set([...lit, ...held]) : held} used={used} pick={pick} /></div>

      <div className="mt-9">
        <div role="group" aria-label="Shortcut style" className="flex flex-wrap justify-center gap-1.5">
          {STYLES.map(s => <button key={s.id} type="button" aria-pressed={s.id === style} onClick={() => setStyle(s.id)} className="chip max-sm:px-3">{s.name}</button>)}
        </div>
        <p className="mt-3 text-center text-[16px]">{about.about}</p>
      </div>
      <div className="mx-auto mt-9 max-w-[640px]">
        <label htmlFor="find" className="block text-center text-[16px]">Press the real keys, tap the ones above, or point at a shortcut below. The cabins do the rest.</label>
        <span className="relative mt-4 block">
          <Glyph plain name="search" weight={2.4} size={17} className="pointer-events-none absolute top-1/2 left-5 -translate-y-1/2 text-quiet" />
          <input id="find" type="search" value={text} onChange={e => setText(e.target.value)} aria-label="Search shortcuts" placeholder="Search, for example: stack" autoComplete="off" className="h-12 w-full rounded-full bg-white pr-5 pl-12 text-[16px] text-ink shadow-[0_0_0_1px_rgb(16_19_26/0.42)] placeholder:text-quiet" />
        </span>
      </div>
      <div className="mx-auto mt-10 max-w-[980px] gap-x-16 md:columns-2">
        {SECTIONS.map(section => {
          const list = shown.filter(r => r.section === section && !r.id.startsWith("jump-")), nine = section === "Focus" ? jumps : [];
          return list.length + nine.length > 0 && (
            <section key={section} className="mb-10 break-inside-avoid">
              <h2 className="font-display text-[26px] tracking-[-0.02em] text-ink">{section}</h2>
              <ul className="-mx-3 mt-2">
                {list.map(r => <li key={r.id} className="break-inside-avoid"><button type="button" {...listen(r.id)} className={item(r.id === now)}>{r.title}<Keys keys={r.keys} /></button></li>)}
                {nine.length > 0 && <li className="break-inside-avoid px-3 py-2 text-[16px]"><span className="flex items-center justify-between gap-4">Focus a column by number<Keys keys={nine[0].keys.slice(0, -1)} /></span><span className="mt-2 flex flex-wrap justify-end gap-1.5">{nine.map(r => <button key={r.id} type="button" aria-label={`${r.title}: ${spoken(r.keys)}`} {...listen(r.id)} className={`cap size-8! ${r.id === now ? "bg-deep! text-white!" : ""}`}>{r.keys.at(-1)}</button>)}</span></li>}
              </ul>
            </section>
          );
        })}
        {!query && <section className="mb-10 break-inside-avoid">
          <h2 className="font-display text-[26px] tracking-[-0.02em] text-ink">By hand</h2>
          <ul className="-mx-3 mt-2">{HAND.map(h => <li key={h.id}><button type="button" {...listen(h.id)} className={item(h.id === now)}>{h.title}<span className="flex shrink-0 items-center gap-1.5 text-[15px] text-quiet">{h.how}</span></button></li>)}</ul>
          <p className="mt-2 text-[15px] text-quiet">Three- and four-finger swipes slide the row too. They are off by default, and nobody has tried them on real hardware yet.</p>
        </section>}
      </div>
      {!shown.length && <p className="text-center text-ink">Nothing matches. <button type="button" className="link" onClick={() => setText("")}>Show them all</button></p>}
    </div>
  );
}
