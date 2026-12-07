import type { SVGProps } from 'react';

export type IconName = 'home' | 'building' | 'message' | 'wrench' | 'globe' | 'arrow' | 'key' | 'check' | 'bell' | 'plus' | 'chevron' | 'shield' | 'spark';

const paths: Record<IconName, React.ReactNode> = {
  home: <><path d="m3 10 9-7 9 7" /><path d="M5 9v11h14V9" /><path d="M9 20v-6h6v6" /></>,
  building: <><path d="M4 21V5l8-3v19" /><path d="M12 9h8v12" /><path d="M2 21h20" /><path d="M7 7h2M7 11h2M7 15h2M16 13h1M16 17h1" /></>,
  message: <><path d="M20 15a3 3 0 0 1-3 3H8l-5 3V7a3 3 0 0 1 3-3h11a3 3 0 0 1 3 3Z" /><path d="M8 9h8M8 13h5" /></>,
  wrench: <><path d="M14.7 6.3a4 4 0 0 0-5 5L3 18l3 3 8.7-6.7a4 4 0 0 0 5-5l-2.6 2.6-2.8-.8-.8-2.8Z" /></>,
  globe: <><circle cx="12" cy="12" r="9" /><path d="M3 12h18M12 3a15 15 0 0 1 0 18M12 3a15 15 0 0 0 0 18" /></>,
  arrow: <><path d="M5 12h14M13 6l6 6-6 6" /></>,
  key: <><circle cx="8" cy="15" r="4" /><path d="m11 12 9-9M16 7l3 3M18 5l2 2" /></>,
  check: <><path d="m5 12 4 4L19 6" /></>,
  bell: <><path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4" /></>,
  plus: <><path d="M12 5v14M5 12h14" /></>,
  chevron: <><path d="m9 18 6-6-6-6" /></>,
  shield: <><path d="M12 3 4 6v6c0 5 3.5 8 8 9 4.5-1 8-4 8-9V6Z" /><path d="m9 12 2 2 4-5" /></>,
  spark: <><path d="m12 3 1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8Z" /><path d="m19 16 .7 2.3L22 19l-2.3.7L19 22l-.7-2.3L16 19l2.3-.7Z" /></>,
};

export function Icon({ name, size = 22, ...props }: SVGProps<SVGSVGElement> & { name: IconName; size?: number }) {
  return <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" {...props}>{paths[name]}</svg>;
}
