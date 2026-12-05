# Light mode — mobile handover (`mehungry_android`)

**Goal:** give the React Native app the same light / dark theme the website shipped
on 2026-12-04 (prod v164, commit `7a83a87f5`): the **same palette, rearranged**
(parchment becomes the surface, charcoal becomes the text, paprika still means
*action*, basil still means *data*), a **Dark / Light / System** choice, **dark
stays the default**, and every text colour passes WCAG 4.5:1 in both themes.

Web reference, if you need to compare: `docs/implementation/infrastructure/design_system.md`
→ *Themes (light / dark)*, and `apps/mehungry_web/assets/css/theme.css`.

Work on a **new branch** in `mehungry_android` (not on whatever is checked out).

---

## 1. Where the mobile app starts (checked 2026-12-04, commit `58c3506`)

| Fact | Where | Why it matters |
|---|---|---|
| Colours are one **static** object `theme.colors` built from `palette` | `src/theme/index.ts` | Good: already role-named (`bg`, `card`, `text`, `primary`…). Bad: it's a constant, so nothing can change at runtime. |
| `theme` is imported by **88 files**, and **84 files** use `StyleSheet.create` at **module scope** | `src/**` | Module-scope styles are computed once at import. Switching theme will not repaint them. **This is the main piece of work** (§4). |
| React Navigation uses `DarkTheme` | `src/navigation/navTheme.ts`, `RootNavigator.tsx:108` | Needs a light variant chosen at runtime. |
| `<StatusBar style="light" />` | `App.tsx:59` | Must follow the theme (`dark` icons on a light background). |
| `"userInterfaceStyle": "dark"`, splash `#1A1613` | `app.json` | Set `userInterfaceStyle` to `"automatic"`, or the "System" option never sees a light OS. The splash can stay dark. |
| **86 hardcoded hex values** outside `src/theme` | Mostly `src/lib/progressOverlay.ts` (23), `LogoMark.tsx` (9), `LogoLoader.tsx` (9), `auth/SocialButton.tsx` (8), `plan/BarcodeScanScreen.tsx` (5), `share/NetworkMark.tsx` (4), `NutritionPanels.tsx`, `ProgressOverlay.tsx`, `push.ts` | Triage per §5: brand marks stay, chart and UI colours go to tokens. |
| **38 `rgba(...)`** literals | `src/**/*.tsx` | Dark-only overlays and tints. Same triage. |
| Zustand + AsyncStorage already installed | `src/store/*`, `package.json` | Use them to persist the choice. No new dependency is needed except `expo-system-ui` (§3.4). |

---

## 2. The light palette (use these exact values)

The light values are **the website's light values**, mapped onto the mobile role
names, so the web and the app look like the same product. The dark column is the
mobile app's **current** values and must not change.

| Role (`theme.colors.*`) | Dark (today, keep) | Light | Notes |
|---|---|---|---|
| `bg` | `#1A1613` | `#F4EEDD` | The old parchment becomes the page |
| `bgElevated` | `#221D19` | `#FBF8EF` | Raised surfaces are *lighter* than the page in light mode |
| `card` | `#221D19` | `#FBF8EF` | |
| `cardAlt` | `#2B2520` | `#ECE4CF` | Inputs, chips, recessed wells |
| `border` | `#3A322B` | `#DCD2B8` | |
| `tabBar` | `#141110` | `#FBF8EF` | Add a top hairline in `border` so the bar still separates |
| `text` | `#F3EDE3` | `#17140F` | The old charcoal becomes the text |
| `textDim` | `#C9BFB1` | `#4A4335` | |
| `textMuted` | `#8C8276` | `#665D4B` | |
| `primary` (paprika, action) | `#E1590E` | `#B04318` | Deeper so it works as text on a light page |
| `primaryBright` (pressed / emphasis) | `#F26B1F` | `#88310F` | In light mode the emphasis shade is **darker**, not brighter |
| `onPrimary` | `#FFFFFF` | `#FFFFFF` | |
| `positive` (basil, data / numbers) | `#45C4AE` | `#146E61` | |
| `positiveSoft` | `#8FDDCE` | `#0E5A4D` | Darker in light mode (same reason as `primaryBright`) |
| `danger` | `#E0533D` | `#B91C1C` | |
| `warning` | `#E0A43D` | `#92400E` | |
| `overlay` (modal scrim) | `rgba(10, 8, 7, 0.72)` | `rgba(23, 20, 15, 0.45)` | |

**Light contrast, all measured:**
- Body text: 14.5–17.3:1. `textDim`: 7.7–9.2. `textMuted`: 5.1–6.1.
- `primary`: 4.5–5.4. `positive`: 4.8–5.8. `danger`: 5.1–6.1. `warning`: 5.6–6.7.
- White on `primary`: 5.7. White on `primaryBright`: 8.4.
- Each range runs from `cardAlt` (worst) to `card` (best).

Two contrast traps the website hit (check for them on mobile too):
1. **A chip with text and a tint of the same accent** (e.g. `color: primary` on a
   `primary` background at 15–20 % opacity) comes out at about 3.5–4.3:1 in light
   mode. Use `primaryBright` / `positiveSoft` for the text in such chips. Those
   are the deeper shades in light mode.
2. **Muted text with extra opacity** (`textMuted` plus `opacity: 0.6`, or an rgba
   copy of it) drops below 4.5:1 on a light page. Use `textMuted` at full
   opacity. If you need a fainter step, add a token; don't use opacity.

---

## 3. Architecture

### 3.1 Theme module

Keep `palette` and the role names. Turn the single `theme` into two colour sets
plus everything that doesn't change:

```ts
// src/theme/index.ts
export type ColorScheme = 'dark' | 'light';
export type ThemePref = 'dark' | 'light' | 'system';

const darkColors = { bg: '#1A1613', /* …current values, unchanged… */ } as const;
const lightColors: Record<keyof typeof darkColors, string> = { bg: '#F4EEDD', /* …§2… */ };

const base = { spacing: (n: number) => n * 4, radius: {/* unchanged */}, font: {/* unchanged */} };

export const themes = {
  dark:  { ...base, scheme: 'dark'  as const, colors: darkColors },
  light: { ...base, scheme: 'light' as const, colors: lightColors },
};
export type Theme = typeof themes.dark;

/** Transitional: the dark theme under the old name, so untouched files keep compiling. */
export const theme = themes.dark;
```

Typing `lightColors` as `Record<keyof typeof darkColors, string>` makes a
missing light value a compile error.

### 3.2 Preference store (same vocabulary as the web)

Use the same values the website stores in `localStorage["mh-theme"]`: `light` |
`dark` | `system`, **default `dark`**. Zustand + AsyncStorage:

```ts
// src/store/theme.ts
export const useThemeStore = create<{ pref: ThemePref; hydrated: boolean; setPref(p: ThemePref): void }>()(
  persist((set) => ({ pref: 'dark', hydrated: false, setPref: (pref) => set({ pref }) }), {
    name: 'mh-theme',
    storage: createJSONStorage(() => AsyncStorage),
    onRehydrateStorage: () => () => useThemeStore.setState({ hydrated: true }),
  }),
);
```

(Follow the existing stores in `src/store/` for the exact persist setup. If
offline mode wraps persistence, keep this store **outside** the query cache:
it's a device preference, not server data.)

### 3.3 Provider + hook

```tsx
// src/theme/ThemeProvider.tsx
const ThemeCtx = createContext<Theme>(themes.dark);

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const pref = useThemeStore((s) => s.pref);
  const system = useColorScheme();                     // react-native; follows the OS live
  const scheme: ColorScheme = pref === 'system' ? (system === 'light' ? 'light' : 'dark') : pref;
  const value = themes[scheme];
  useEffect(() => { SystemUI.setBackgroundColorAsync(value.colors.bg); }, [value]);
  return <ThemeCtx.Provider value={value}>{children}</ThemeCtx.Provider>;
}
export const useTheme = () => useContext(ThemeCtx);

/** Replacement for module-scope StyleSheet.create: styles rebuilt only when the theme changes. */
export function makeStyles<T extends StyleSheet.NamedStyles<T>>(factory: (t: Theme) => T) {
  return () => { const t = useTheme(); return useMemo(() => StyleSheet.create(factory(t)), [t]); };
}
```

### 3.4 App shell

- Wrap the app in `<ThemeProvider>` inside `App.tsx`.
- `<StatusBar style={scheme === 'light' ? 'dark' : 'light'} />`.
- `navTheme.ts` becomes a function of the theme: `DefaultTheme` + light colours,
  or `DarkTheme` + dark colours (`background: bg`, `card: tabBar`, `text: text`,
  `border: border`, `primary: primary`). Pass it from `RootNavigator`.
- `app.json`: `"userInterfaceStyle": "automatic"` (otherwise `useColorScheme()`
  always reports dark). Add `expo-system-ui` (needed for `"automatic"` on Android,
  and to set the root background so screen transitions don't flash dark).
- **No wrong-theme flash:** keep the splash screen up until
  `useThemeStore.hydrated` is true, the same way the website applies the theme
  before first paint. The splash itself can stay dark.

---

## 4. Migrating the screens (the bulk of the work)

The pattern, once per file:

```tsx
// before
import { theme } from '../theme';
const styles = StyleSheet.create({ box: { backgroundColor: theme.colors.card } });
export function Foo() { return <View style={styles.box} />; }

// after
import { makeStyles, useTheme } from '../theme';
const useStyles = makeStyles((t) => ({ box: { backgroundColor: t.colors.card } }));
export function Foo() { const styles = useStyles(); return <View style={styles.box} />; }
```

- Inline uses (`color={theme.colors.primary}` on icons, `placeholderTextColor`,
  `ActivityIndicator color`, `tintColor`, `RefreshControl`) become
  `const t = useTheme()` + `t.colors.*`.
- **Order:**
  1. The shell: navigation, tab bar, headers.
  2. Shared components in `src/components`.
  3. The 5 tabs' main screens.
  4. The remaining screens.

  After every step, grep for `import { theme }` to see what's left. When it's
  zero, delete the transitional `theme` export (§3.1).
- Charts drawn with `react-native-svg` take their colours from `useTheme()`.

---

## 5. Hardcoded colours: triage rules (same as the website)

| Kind | Rule |
|---|---|
| **Brand marks** (`LogoMark`, `LogoLoader`, `NetworkMark`, the Google / Facebook buttons in `SocialButton`) | **Keep the fixed brand colours.** If the logo has a text part that's light-on-dark, give it a `textColor` prop fed from `t.colors.text`. |
| **Charts / data colours** (`progressOverlay.ts` ×23, `ProgressOverlay.tsx`, `NutritionPanels.tsx`) | Neutral parts (gridlines, axes, panel strokes, labels) → `border` / `textMuted` / `card`. The series accents must stay distinguishable on **both** backgrounds: give the categorical series palette a light variant, at ≥ 3:1 against `card`. |
| **Overlays on photos** (scrims, buttons over images) | Keep dark-on-photo and `#FFFFFF` text: they sit on images, not on the theme surface. |
| **Panel tints / wells** (`rgba(0,0,0,0.2)`-style darkening on a card) | Turn grey on a light page. Use `cardAlt` (or a new `shade` token: black in dark, about `rgba(191,168,114,0.2)` in light). |
| **Status text** (red / amber / green literals) | Use `danger` / `warning` / `positive` tokens. Light values in §2. |
| **Camera / barcode viewfinder** (`BarcodeScanScreen`) | Probably stays dark (it overlays the camera feed). Check and decide per element. |
| **Push notification colour** (`push.ts`) | It's the Android notification accent, not in-app UI. Leave it. |

---

## 6. The choice in the UI

- **Profile screen → "Appearance"**: a segmented control **Dark / Light / System**,
  next to the language choice. This is the main control, the same as the
  website's `/profile`.
- **Optional quick toggle:** a sun / moon icon button in the profile header or
  the app header. On the web it's in the sidebar and the phone header.
  - In dark mode it shows a sun; in light mode, a moon.
  - Animation: about 150 ms ease-out, scale 0.9 on press, and an icon swap of
    about 350 ms with a slight overshoot.
  - Skip the animation when `AccessibilityInfo.isReduceMotionEnabled()` is true.
- Labels, using the same wording as the web (EN / EL):
  - Appearance / Εμφάνιση
  - Dark / Σκούρο
  - Light / Ανοιχτό
  - System / Σύστημα
  - Toggle accessibility label: "Switch between light and dark theme"
- The choice is **per device** (AsyncStorage). The web keeps its choice per
  browser too, so it doesn't sync with the website today.

---

## 7. Out of scope (don't build without a decision)

- **Saving the choice on the account**, so it follows the user across devices and
  the website. There is **no API field** for it in `mobile_api_spec.md` today. It
  would need a `user_profiles` column plus `GET/PUT /api/v1/me/profile`
  (`theme`: `"dark" | "light" | "system"`) on the server first, and a spec update.
- Changing the default to `system`. The website still defaults to dark; change
  both together.
- The splash screen and app icon stay as they are.

---

## 8. Verification checklist

- [ ] **No change in dark mode:** take screenshots of the main screens before you
  start and after you finish; they should match.
- [ ] **Light mode, every screen:**
  - the 5 tabs;
  - recipe detail;
  - create recipe;
  - plan / calendar and meal editor;
  - basket and shared basket;
  - journal / progress (charts!);
  - nutritionist screens;
  - share sheet;
  - onboarding;
  - auth (login, register);
  - feedback;
  - barcode scan;
  - empty, loading, error and offline states;
  - modals and bottom sheets;
  - toasts.
- [ ] **Contrast:**
  - Text has no faint grey-on-cream.
  - Chips are readable (the trap in §2, item 1).
  - Charts are readable on `card`.
- [ ] **System:** set the app to System, switch the OS between light and dark while
  the app is open, and confirm it follows live. Test this on Android and iOS.
- [ ] **Persistence:** pick Light, kill the app and relaunch. It should open light
  with no dark flash (the splash stays up until the store is hydrated).
- [ ] **Shell:** the status bar icons are readable in both themes. The Android
  navigation bar and the background during screen transitions match the theme.
- [ ] **Reduced motion:** with reduced motion on in the OS, the toggle doesn't
  animate.
- [ ] **Tests:** the existing tests pass. Add one for the store (default `dark`,
  and that the choice persists) and one for `ThemeProvider`'s resolution of
  `system`.

## 9. Docs to update in the same change

- `mehungry_android`: describe the theme system wherever the design system is
  documented (`react_native_app_prompt.md` says "Dark theme by default"; add the
  light theme, the role-name rule and the `makeStyles` pattern). Note in
  `cross_platform_maintenance.md` if that's where iOS / Android differences are
  tracked (`expo-system-ui`, nav bar colour).
- This repo: nothing, unless §7 (saving on the account) is built, in which case
  update `mobile_api_spec.md`.
