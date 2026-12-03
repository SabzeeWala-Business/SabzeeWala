import React from 'react';

/**
 * Decorative Blinkit-inspired quick-commerce & fresh-produce backdrop.
 * Matches the mobile app's CategoryThemedBackground: soft green/cream gradient,
 * organic glow blobs, and scattered tilted miniature produce vector icons.
 */
export default function AdminThemedBackground({ variant = 'main' }) {
  const patternId = `sz-produce-tile-${variant}`;

  return (
    <div className={`sz-themed-bg sz-themed-bg-${variant}`} aria-hidden="true">
      <div className="sz-themed-bg-blobs">
        <span className="sz-blob sz-blob-1" />
        <span className="sz-blob sz-blob-2" />
        <span className="sz-blob sz-blob-3" />
        <span className="sz-blob sz-blob-4" />
      </div>

      <svg
        className="sz-themed-bg-pattern"
        width="100%"
        height="100%"
        xmlns="http://www.w3.org/2000/svg"
      >
        <defs>
          <pattern
            id={patternId}
            width="280"
            height="280"
            patternUnits="userSpaceOnUse"
          >
            {/* 1. Tomato (top-left) */}
            <g transform="translate(36, 38) rotate(-18) scale(0.95)">
              <circle cx="0" cy="2" r="11" fill="#f87171" />
              <path
                d="M-5 -8 C-2 -4 2 -4 5 -8 L2 -10 L0 -14 L-2 -10 Z"
                fill="#16a34a"
              />
              <circle cx="-4" cy="-2" r="2.2" fill="#ffffff" opacity="0.55" />
            </g>

            {/* 2. Carrot (top-mid) */}
            <g transform="translate(128, 30) rotate(22) scale(0.92)">
              <path
                d="M-6 -4 L6 -4 L1.8 14 C1.2 16 -1.2 16 -1.8 14 Z"
                fill="#fb923c"
              />
              <path
                d="M0 -4 L-4 -12 M0 -4 L0 -13 M0 -4 L4 -12"
                stroke="#16a34a"
                strokeWidth="2.2"
                strokeLinecap="round"
                fill="none"
              />
              <line x1="-2" y1="2" x2="2" y2="2" stroke="#fed7aa" strokeWidth="1.5" strokeLinecap="round" />
            </g>

            {/* 3. Leafy Greens / Spinach (top-right) */}
            <g transform="translate(226, 46) rotate(-12) scale(0.96)">
              <path
                d="M0 11 C-9 8 -11 -4 0 -12 C11 -4 9 8 0 11 Z"
                fill="#22c55e"
              />
              <path
                d="M0 12 L0 -7 M0 4 L-5 0 M0 0 L5 -3"
                stroke="#bbf7d0"
                strokeWidth="1.6"
                strokeLinecap="round"
                fill="none"
              />
            </g>

            {/* 4. Lemon / Citrus Wedge (row 2 left) */}
            <g transform="translate(82, 102) rotate(16) scale(0.92)">
              <ellipse cx="0" cy="0" rx="11" ry="8.5" fill="#facc15" />
              <circle cx="-11" cy="0" r="2" fill="#eab308" />
              <circle cx="11" cy="0" r="2" fill="#eab308" />
              <ellipse cx="-2" cy="-2.5" rx="4" ry="1.8" fill="#fef9c3" opacity="0.7" />
            </g>

            {/* 5. Quick-Commerce Bolt / Basket (center) */}
            <g transform="translate(178, 108) rotate(-8) scale(0.9)">
              <rect x="-11" y="-4" width="22" height="14" rx="4" fill="#34d399" />
              <path
                d="M-6 -4 L-3 -10 M6 -4 L3 -10"
                stroke="#059669"
                strokeWidth="2.2"
                strokeLinecap="round"
              />
              <path
                d="M1 -1 L-3 4 H1 L-1 8 L4 3 H0 Z"
                fill="#fef08a"
              />
            </g>

            {/* 6. Radish / Red Onion (row 2 right) */}
            <g transform="translate(254, 134) rotate(24) scale(0.88)">
              <path
                d="M0 12 C-8 9 -10 -1 0 -6 C10 -1 8 9 0 12 Z"
                fill="#e879f9"
              />
              <path
                d="M0 -6 C-3 -11 -7 -11 -6 -7 M0 -6 C0 -12 4 -12 3 -7 M0 -6 C4 -10 7 -9 5 -6"
                stroke="#16a34a"
                strokeWidth="2"
                strokeLinecap="round"
                fill="none"
              />
            </g>

            {/* 7. Capsicum / Bell Pepper (row 3 left) */}
            <g transform="translate(30, 174) rotate(14) scale(0.92)">
              <rect x="-10" y="-7" width="9" height="17" rx="4.5" fill="#4ade80" />
              <rect x="-4" y="-8" width="9" height="18" rx="4.5" fill="#22c55e" />
              <rect x="2" y="-7" width="8" height="17" rx="4" fill="#4ade80" />
              <path d="M0 -8 L2 -13" stroke="#15803d" strokeWidth="2.2" strokeLinecap="round" />
            </g>

            {/* 8. Fresh Apple (row 3 mid) */}
            <g transform="translate(134, 184) rotate(-20) scale(0.92)">
              <path
                d="M0 -5 C-7 -9 -12 -2 -10 6 C-8 12 -3 13 0 11 C3 13 8 12 10 6 C12 -2 7 -9 0 -5 Z"
                fill="#fb7185"
              />
              <path d="M0 -5 L1 -11" stroke="#78350f" strokeWidth="1.8" strokeLinecap="round" />
              <ellipse cx="4" cy="-9" rx="3.5" ry="1.8" transform="rotate(-20 4 -9)" fill="#22c55e" />
            </g>

            {/* 9. Mango / Avocado Pear (row 3 right) */}
            <g transform="translate(222, 206) rotate(19) scale(0.92)">
              <path
                d="M0 -11 C5 -11 10 -2 9 6 C8 12 3 14 -1 13 C-6 12 -10 6 -8 -1 C-6 -7 -3 -11 0 -11 Z"
                fill="#fbbf24"
              />
              <circle cx="0" cy="4" r="3.4" fill="#d97706" opacity="0.35" />
            </g>

            {/* 10. Pea Pod (bottom left) */}
            <g transform="translate(74, 246) rotate(-25) scale(0.9)">
              <path
                d="M-12 0 C-6 -7 6 -7 12 0 C6 7 -6 7 -12 0 Z"
                fill="#4ade80"
              />
              <circle cx="-5" cy="0" r="2.6" fill="#16a34a" />
              <circle cx="0" cy="0" r="2.6" fill="#16a34a" />
              <circle cx="5" cy="0" r="2.6" fill="#16a34a" />
            </g>

            {/* 11. Orange / Mandarin (bottom right-mid) */}
            <g transform="translate(172, 252) rotate(12) scale(0.9)">
              <circle cx="0" cy="1" r="10" fill="#fb923c" />
              <ellipse cx="3" cy="-9" rx="4" ry="2" transform="rotate(-18 3 -9)" fill="#16a34a" />
              <circle cx="-3.5" cy="-2.5" r="2" fill="#ffedd5" opacity="0.65" />
            </g>
          </pattern>
        </defs>

        <rect width="100%" height="100%" fill={`url(#${patternId})`} />
      </svg>
    </div>
  );
}
