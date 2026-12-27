import type { Metadata } from "next";
import { Body, CABINS, Clouds, Hanger, Wire } from "@/components/cabin";
import { Glyph } from "@/components/glyph";
import { Inline } from "@/components/inline";
import { PageHead } from "@/components/page-head";
import { Art } from "@/components/release-art";
import { WhatsNew } from "@/components/whats-new";
import type { Release } from "@/content/types";
import { releases } from "@/lib/content";
import { date } from "@/lib/date";
import { RELEASES, SITE } from "@/lib/site";

export const metadata: Metadata = { title: "Changelog", description: "What changed in each version of Sash.", alternates: { canonical: `${SITE}/changelog` } };

type Item = NonNullable<Release["added"]>[number];
const name = (i: Item) => /^\*\*(.+?)\.?\*\*/.exec(i.text)?.[1] ?? "";

/** A release comes in as a line of cabins, one for each new thing. The newest arrives by day, the ones before it at dusk. */
function Ride({ r, day }: { r: Release; day: boolean }) {
  const scene = day ? "day" : "dusk", items = r.added ?? [], round = items.length < 9 ? [...items, ...items] : items;
  return (
    <div className={`relative left-1/2 isolate h-[clamp(330px,36vw,480px)] w-[min(1280px,100vw-24px)] -translate-x-1/2 overflow-hidden rounded-[28px] bg-linear-to-b ${day ? "from-[#2140a0] via-[#6496e4] via-60% to-[#cfe2f7]" : "from-[#0f1130] via-[#6d4486] via-58% to-[#ff9d72]"}`}>
      <Clouds scene={scene} art="mid" className="-bottom-[20%] h-[64%]" />
      <h2 className="absolute inset-x-0 top-[4.5%] text-center font-display text-[clamp(116px,18vw,248px)] leading-none tracking-[-0.055em] text-white!">{r.version}</h2>
      <Wire className="top-[43%]" />
      <div aria-hidden className="ride absolute top-[calc(43%-2px)] left-0 flex w-max" style={{ animationDuration: `${round.length * 6.5}s` }}>
        {[0, 1].map(k => <div key={k} className="flex shrink-0 gap-5 pr-5">{round.map((it, i) => (
          <a key={i} tabIndex={-1} href={it.art ? `#${it.art}` : `#v${r.version}-new`} className="group block shrink-0" style={{ width: Math.max(150, name(it).length * 8.2 + 74) }}>
            <span className="sway block origin-[50%_12px]" style={{ animationDelay: `${-((i * 1.9 + k) % 6)}s` }}><Hanger /><Body {...CABINS[i % CABINS.length]} rider={undefined} tall={132} day={day} name={name(it)}><Glyph name={it.icon} size={44} weight={1.5} className={`transition-transform duration-300 ease-spring group-hover:scale-125 ${day ? "text-white [--lit:#ffc54d]" : "text-[#5e2b25]"}`} /></Body></span>
          </a>
        ))}</div>)}
      </div>
      <Clouds scene={scene} art="front" className="-bottom-[17%] z-10 h-[36%]" />
    </div>
  );
}

export default function Changelog() {
  return (
    <main id="main" className="overflow-x-clip pt-12 pb-28 md:pt-14">
      <div className="shell">
        <PageHead title={<>What is <em>new</em></>}>Every version of Sash, and what came in on it. The builds are on the <a href={RELEASES} className="link">releases page</a>.</PageHead>
        <ol className="mt-10 grid gap-28">
          {releases.map((r, n) => {
            const shown = r.added?.filter(i => i.art) ?? [], rest = r.added?.filter(i => !i.art) ?? [];
            return (
              <li key={r.version} id={`v${r.version}`} className="min-w-0 scroll-mt-24">
                <Ride r={r} day={n === 0} />
                <p className="title-section mt-9 text-center">{r.title}</p>
                <time dateTime={r.date} className="mt-1.5 block text-center text-[16px] text-quiet">{date(r.date)}</time>
                {shown.length > 0 && (
                  <ul className="mt-12 grid gap-x-7 gap-y-14 md:grid-cols-2">
                    {shown.map(({ text, art }, i) => (
                      <li key={art} id={art} className={`scroll-mt-28 text-center ${i ? "" : "md:col-span-2"}`}>
                        <Art name={art!} />
                        <h3 className="mt-5 font-display text-[29px] leading-tight font-normal tracking-[-0.02em]">{name({ text, icon: "strip" })}</h3>
                        <p className="mx-auto mt-1.5 max-w-[46ch] text-[16.500px] leading-normal text-balance"><Inline text={text.replace(/^\*\*.+?\*\*\s*/, "")} /></p>
                      </li>
                    ))}
                  </ul>
                )}
                {rest.length > 0 && <div id={`v${r.version}-new`} className="scroll-mt-36"><WhatsNew items={rest} /></div>}
                <div className="mx-auto mt-14 grid max-w-[980px] gap-x-14 gap-y-9 md:grid-flow-col md:auto-cols-fr">
                  {([["Fixed", r.fixed], ["Good to know", r.notes]] as const).map(([title, items]) => items && items.length > 0 && (
                    <section key={title}>
                      <h3 className="text-center font-display text-[26px] font-normal tracking-[-0.02em]">{title}</h3>
                      <ul className={`mt-4 grid gap-x-10 gap-y-4 text-[16px] leading-normal ${r.fixed ? "" : "md:grid-cols-3"}`}>{items.map(t => <li key={t} className="flex gap-3"><Glyph name="check" size={18} weight={2.4} className="mt-[3px] shrink-0 text-ink" /><span><Inline text={t} /></span></li>)}</ul>
                    </section>
                  ))}
                </div>
              </li>
            );
          })}
        </ol>
      </div>
    </main>
  );
}
