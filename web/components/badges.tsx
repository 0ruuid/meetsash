import { asset } from "@/lib/site";

/** Places that list Sash. The Product Hunt picture comes from them, because its words change with the launch. */
export const Badges = ({ className = "" }: { className?: string }) => (
  <p className={`flex flex-wrap items-center justify-center gap-4 ${className}`}>
    <a href="https://www.producthunt.com/products/sash-2?embed=true&utm_source=badge-featured&utm_medium=badge&utm_campaign=badge-sash-2" target="_blank" rel="noopener noreferrer" className="transition-transform duration-300 ease-spring hover:-translate-y-0.5"><img alt="Sash - A free Mac window manager that keeps windows in one row | Product Hunt" width={250} height={54} loading="lazy" src="https://api.producthunt.com/widgets/embed-image/v1/featured.svg?post_id=1385544&theme=light" className="h-[54px] w-[250px]" /></a>
    <a href="https://macindex.app/apps/sash/" target="_blank" rel="noopener" className="transition-transform duration-300 ease-spring hover:-translate-y-0.5"><img alt="Sash on MacIndex" width={241} height={54} loading="lazy" src={asset("/media/macindex.svg")} className="h-[54px] w-auto" /></a>
  </p>
);
