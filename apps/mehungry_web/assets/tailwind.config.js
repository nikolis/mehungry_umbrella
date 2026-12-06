// See the Tailwind configuration guide for advanced usage
// https://tailwindcss.com/docs/configuration

const plugin = require("tailwindcss/plugin")
const fs = require("fs")
const path = require("path")

module.exports = {
  content: [
    "./js/**/*.js",
    "../lib/mehungry_web.ex",
    "../lib/mehungry_web/**/*.*ex"
  ],
  theme: {
    extend: {
      spacing: {
        '120': '50rem',
      },
      colors: {
        // Keyboard focus ring (worklist 3-A): one token, both themes.
        focus: 'rgb(var(--c-focus) / <alpha-value>)',
        primary: {
          50: '#FFF7ED',
          100: '#FFEDD5',
          200: '#FED7AA',
          300: '#FDBA74',
          400: '#FB923C',
          500: '#F97316',
          600: '#EA580C',
          700: '#C2410C',
          800: '#9A3412',
          900: '#7C2D12',
        },
        secondary: {
          50: '#F0FDFA',
          100: '#CCFBF1',
          200: '#99F6E4',
          300: '#5EEAD4',
          400: '#2DD4BF',
          500: '#14B8A6',
          600: '#0D9488',
          700: '#0F766E',
          800: '#115E59',
          900: '#134E4A',
        },
        accent: {
          50: '#F5F3FF',
          100: '#EDE9FE',
          200: '#DDD6FE',
          300: '#C4B5FD',
          400: '#A78BFA',
          500: '#8B5CF6',
          600: '#7C3AED',
          700: '#6D28D9',
          800: '#5B21B6',
          900: '#4C1D95',
        },
              slate: {
          50: '#F8FAFC',
          100: '#F1F5F9',
          200: '#E2E8F0',
          300: '#CBD5E1',
          400: '#94A3B8',
          500: '#64748B',
          600: '#475569',
          700: '#334155',
          800: '#1E293B',
          900: '#0F172A',
        },
        success: { 500: '#10B981' },
        warning: { 500: '#F59E0B' },
        error: { 500: '#EF4444' },
        info: { 500: '#3B82F6' },
        // Design tokens are CSS variables (css/theme.css) so the light theme can
        // redefine them under [data-theme="light"]. Names are roles: ink* =
        // surfaces, parchment* = text. See design_system.md.
        ink: {
          DEFAULT: 'rgb(var(--c-ink) / <alpha-value>)',
          panel: 'rgb(var(--c-ink-panel) / <alpha-value>)',
          panel2: 'rgb(var(--c-ink-panel2) / <alpha-value>)',
        },
        line: 'rgb(var(--c-line) / <alpha-value>)',
        hover: 'rgb(var(--c-hover) / <alpha-value>)',
        sunken: 'rgb(var(--c-sunken) / <alpha-value>)',
        // Tint for recessed wells on a panel (was bg-black/20).
        shade: 'rgb(var(--c-shade) / <alpha-value>)',
        paprika: {
          DEFAULT: 'rgb(var(--c-paprika) / <alpha-value>)',
          soft: 'rgb(var(--c-paprika-soft) / <alpha-value>)',
        },
        basil: {
          DEFAULT: 'rgb(var(--c-basil) / <alpha-value>)',
          soft: 'rgb(var(--c-basil-soft) / <alpha-value>)',
        },
        parchment: {
          DEFAULT: 'rgb(var(--c-parchment) / <alpha-value>)',
          dim: 'rgb(var(--c-parchment-dim) / <alpha-value>)',
        },
        // Status only, always with an icon or text (worklist 3-B).
        status: {
          ok: 'rgb(var(--c-ok) / <alpha-value>)',
          warn: 'rgb(var(--c-warn) / <alpha-value>)',
          crit: 'rgb(var(--c-crit) / <alpha-value>)',
          info: 'rgb(var(--c-info) / <alpha-value>)',
        },
      },
      fontFamily: {
        display: ['"Literata"', '"Iowan Old Style"', '"Palatino Linotype"', '"Book Antiqua"', 'Georgia', 'serif'],
      },
      keyframes: {
        sweep: {
          '0%': { transform: 'translateX(-120%)' },
          '100%': { transform: 'translateX(420%)' },
        },
        // Landing hero: a finding leaves the evidence ladder and lands as a note.
        'note-land': {
          '0%': { opacity: '0', transform: 'translateY(-28px) scale(0.97)' },
          '100%': { opacity: '1', transform: 'translateY(0) scale(1)' },
        },
        'rung-in': {
          '0%': { opacity: '0', transform: 'translateX(-12px)' },
          '100%': { opacity: '1', transform: 'translateX(0)' },
        },
      },
      animation: {
        sweep: 'sweep 1s ease-in-out infinite',
        'note-land': 'note-land 700ms cubic-bezier(0.2, 0.8, 0.2, 1) 900ms both',
        'rung-in': 'rung-in 420ms ease-out both',
      },
    },
  },
  plugins: [
    require("@tailwindcss/forms"),
    // Allows prefixing tailwind classes with LiveView classes to add rules
    // only when LiveView classes are applied, for example:
    //
    //     <div class="phx-click-loading:animate-ping">
    //
    plugin(({addVariant}) => addVariant("phx-no-feedback", [".phx-no-feedback&", ".phx-no-feedback &"])),
    plugin(({addVariant}) => addVariant("phx-click-loading", [".phx-click-loading&", ".phx-click-loading &"])),
    plugin(({addVariant}) => addVariant("phx-submit-loading", [".phx-submit-loading&", ".phx-submit-loading &"])),
    plugin(({addVariant}) => addVariant("phx-change-loading", [".phx-change-loading&", ".phx-change-loading &"])),

    // Embeds Heroicons (https://heroicons.com) into your app.css bundle
    // See your `CoreComponents.icon/1` for more information.
    //
    plugin(function({matchComponents, theme}) {
      let iconsDir = path.join(__dirname, "../../../deps/heroicons/optimized")
      let values = {}
      let icons = [
        ["", "/24/outline"],
        ["-solid", "/24/solid"],
        ["-mini", "/20/solid"],
        ["-micro", "/16/solid"]
      ]
      icons.forEach(([suffix, dir]) => {
        fs.readdirSync(path.join(iconsDir, dir)).forEach(file => {
          let name = path.basename(file, ".svg") + suffix
          values[name] = {name, fullPath: path.join(iconsDir, dir, file)}
        })
      })
      matchComponents({
        "hero": ({name, fullPath}) => {
          let content = fs.readFileSync(fullPath).toString().replace(/\r?\n|\r/g, "")
          let size = theme("spacing.6")
          if (name.endsWith("-mini")) {
            size = theme("spacing.5")
          } else if (name.endsWith("-micro")) {
            size = theme("spacing.4")
          }
          var ret_obj =  {
            [`--hero-${name}`]: `url('data:image/svg+xml;utf8,${content}')`,
            "-webkit-mask": `var(--hero-${name})`,
            "mask": `var(--hero-${name})`,
            "mask-repeat": "no-repeat",
            "background-color": "currentColor",
            "vertical-align": "middle",
            "display": "inline-block",
            "width": size,
            "height": size
          }
          return ret_obj;
        }
      }, {values})
    })
  ]
}
