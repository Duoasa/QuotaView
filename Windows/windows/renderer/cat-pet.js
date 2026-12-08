import { React } from "./react.js";

const h = React.createElement;

export function CatPawIcon({ size = 14, className = "" }) {
  return h(
    "svg",
    {
      className: `cat-paw-icon ${className}`.trim(),
      width: size,
      height: size,
      viewBox: "0 0 24 24",
      fill: "currentColor",
      "aria-hidden": true,
    },
    h("path", {
      d: "M12 1.8C6.36 1.8 1.8 6.36 1.8 12c0 4.51 2.92 8.33 6.97 9.68.51.09.7-.22.7-.49 0-.24-.01-1.05-.01-1.9-2.56.47-3.22-.62-3.43-1.2-.12-.29-.61-1.2-1.05-1.44-.36-.19-.87-.66-.01-.68.8-.01 1.38.74 1.57 1.05.92 1.54 2.38 1.11 2.97.84.09-.66.36-1.11.65-1.36-2.27-.26-4.65-1.13-4.65-5.04 0-1.11.4-2.03 1.05-2.74-.1-.26-.46-1.31.1-2.72 0 0 .86-.27 2.81 1.05.82-.23 1.69-.34 2.56-.34.87 0 1.74.12 2.56.34 1.95-1.33 2.81-1.05 2.81-1.05.56 1.41.2 2.46.1 2.72.65.71 1.05 1.62 1.05 2.74 0 3.92-2.39 4.78-4.66 5.03.37.32.69.93.69 1.89 0 1.36-.01 2.46-.01 2.8 0 .27.19.59.7.49 4.04-1.35 6.96-5.17 6.96-9.68 0-5.64-4.56-10.2-10.2-10.2z",
    }),
  );
}

export function CatRope({ walking, dir }) {
  return h(
    "div",
    {
      className: `cat-rope-hit ${walking ? "is-pulling" : "is-slack"} ${dir < 0 ? "dir-left" : "dir-right"}`,
      "aria-hidden": true,
    },
    h(
      "svg",
      {
        className: "cat-rope-svg",
        viewBox: "0 0 18 10",
        fill: "none",
      },
      h("path", {
        className: "cat-rope-line",
        d: walking ? "M 0 5 Q 9 3.5 18 5" : "M 0 5 Q 9 8.5 18 5.5",
        stroke: "url(#octoRopeGrad)",
        strokeWidth: "2",
        strokeLinecap: "round",
      }),
      h(
        "defs",
        null,
        h(
          "linearGradient",
          {
            id: "octoRopeGrad",
            x1: "0",
            y1: "5",
            x2: "18",
            y2: "5",
            gradientUnits: "userSpaceOnUse",
          },
          h("stop", { offset: "0%", stopColor: "#58a6ff" }),
          h("stop", { offset: "50%", stopColor: "#a371f7" }),
          h("stop", { offset: "100%", stopColor: "#f0f6fc" }),
        ),
      ),
    ),
  );
}

export function WalkingCat({
  walking = false,
  paused = false,
  patrol = true,
  dir = 1,
  alert = false,
  onTogglePause,
  t,
}) {
  const [hop, setHop] = React.useState(false);
  const timerRef = React.useRef(null);

  React.useEffect(() => () => clearTimeout(timerRef.current), []);

  const handleClick = (event) => {
    event.stopPropagation();
    setHop(true);
    clearTimeout(timerRef.current);
    onTogglePause?.(!paused);
    timerRef.current = setTimeout(() => setHop(false), 450);
  };

  const label = !patrol
    ? t("章鱼猫休息中", "Octocat resting")
    : paused
      ? t("点击继续巡逻", "Click to resume patrol")
      : t("章鱼猫巡逻中 · 点击暂停", "Octocat pulling · Click to pause");

  return h(
    "button",
    {
      type: "button",
      className: `cat-puller-hit ${walking ? "is-walking" : "is-resting"} ${paused || !patrol ? "is-paused" : ""} ${dir < 0 ? "dir-left" : "dir-right"} ${alert ? "is-alert" : ""} ${hop ? "is-hopping" : ""}`,
      onClick: handleClick,
      "aria-label": label,
    },
    alert && h("span", { className: "cat-alert-badge" }, "!"),
    !alert &&
      !walking &&
      h("span", { className: "cat-mood-float" }, paused || !patrol ? "z" : "✦"),
    // Clean, iconic pearl-white GitHub Octocat floating freely (no box, no uncanny mask)
    h(
      "svg",
      {
        className: "cat-svg",
        viewBox: "0 0 64 52",
        fill: "none",
        xmlns: "http://www.w3.org/2000/svg",
      },
      h(
        "defs",
        null,
        h(
          "linearGradient",
          { id: "octoWhite", x1: "16", y1: "4", x2: "48", y2: "48", gradientUnits: "userSpaceOnUse" },
          h("stop", { offset: "0%", stopColor: "#ffffff" }),
          h("stop", { offset: "70%", stopColor: "#e6edf3" }),
          h("stop", { offset: "100%", stopColor: "#cbd5e1" }),
        ),
      ),
      // Iconic waving left tentacle
      h(
        "g",
        { className: "octo-tentacle octo-t1" },
        h("path", {
          d: "M 20 35 C 12 35, 9 29, 6 26 C 4.5 24.8, 3 26.8, 5 29 C 8 33, 12 39, 20 39",
          fill: "url(#octoWhite)",
          stroke: "#0d1117",
          strokeWidth: "1.6",
          strokeLinecap: "round",
          strokeLinejoin: "round",
        }),
      ),
      // Back walking tentacles
      h(
        "g",
        { className: "octo-tentacle octo-t2" },
        h("path", {
          d: "M 23 37 C 20 42, 18.5 45.5, 21.5 46.8 C 24 47.6, 26 44, 27 39",
          fill: "#d0d7de",
          stroke: "#0d1117",
          strokeWidth: "1.5",
          strokeLinecap: "round",
        }),
      ),
      h(
        "g",
        { className: "octo-tentacle octo-t4" },
        h("path", {
          d: "M 38 37 C 40 42, 42.5 45.5, 45.5 46.2 C 47.5 46.5, 47.5 43.5, 44 38",
          fill: "#d0d7de",
          stroke: "#0d1117",
          strokeWidth: "1.5",
          strokeLinecap: "round",
        }),
      ),
      // Torso + Front walking tentacles
      h(
        "g",
        { className: "cat-body-group" },
        h("path", {
          d: "M 22 30 C 21 36, 22 40.5, 26.5 41.5 L 40.5 41.5 C 44.5 40.5, 45 36, 43.5 30 Z",
          fill: "url(#octoWhite)",
          stroke: "#0d1117",
          strokeWidth: "1.6",
          strokeLinejoin: "round",
        }),
        h(
          "g",
          { className: "octo-tentacle octo-t3" },
          h("path", {
            d: "M 27.5 39.5 C 26.5 44.5, 27.5 47.5, 30.5 47.5 C 33 47.5, 33 44, 32.5 39.5",
            fill: "url(#octoWhite)",
            stroke: "#0d1117",
            strokeWidth: "1.5",
            strokeLinecap: "round",
          }),
        ),
        h(
          "g",
          { className: "octo-tentacle octo-t5" },
          h("path", {
            d: "M 34.5 39.5 C 35.5 44.5, 37.5 47.5, 40.5 47.2 C 42.8 46.8, 42 43.5, 39.5 39.5",
            fill: "url(#octoWhite)",
            stroke: "#0d1117",
            strokeWidth: "1.5",
            strokeLinecap: "round",
          }),
        ),
      ),
      // Sleek Cute Octocat Head (pure pearl-white with cute inner ears + glossy eyes)
      h(
        "g",
        { className: "cat-head" },
        h("path", {
          d: "M 19.5 17.5 C 17.8 12, 19.2 6.2, 21.2 5.4 C 23.2 4.8, 27 7.5, 29.5 9.8 C 32 9.1, 36.5 9.1, 39.5 9.8 C 42 7.5, 45.8 4.8, 47.8 5.4 C 49.8 6.2, 51.2 12, 49.5 17.5 C 52 20.5, 52.5 24.8, 50.2 28.5 C 47.6 32.2, 41.8 33.4, 34.5 33.4 C 27.2 33.4, 21.4 32.2, 18.8 28.5 C 16.5 24.8, 17 20.5, 19.5 17.5 Z",
          fill: "url(#octoWhite)",
          stroke: "#0d1117",
          strokeWidth: "1.7",
          strokeLinejoin: "round",
        }),
        // Soft pastel inner ears
        h("path", { d: "M 21.5 14 L 22.2 8.8 L 26.8 11.8 Z", fill: "#ff9eb5", opacity: "0.8" }),
        h("path", { d: "M 47.5 14 L 46.8 8.8 L 42.2 11.8 Z", fill: "#ff9eb5", opacity: "0.8" }),
        // Cute big glossy eyes
        h(
          "g",
          { className: "cat-eyes" },
          h("ellipse", { cx: "30.5", cy: "22.2", rx: "2.4", ry: "2.8", fill: "#0d1117" }),
          h("circle", { cx: "31.3", cy: "21.2", r: "0.95", fill: "#ffffff" }),
          h("ellipse", { cx: "42", cy: "22.2", rx: "2.4", ry: "2.8", fill: "#0d1117" }),
          h("circle", { cx: "42.8", cy: "21.2", r: "0.95", fill: "#ffffff" }),
        ),
        // Rosy blush
        h("ellipse", { cx: "26", cy: "25.4", rx: "2.2", ry: "1.2", fill: "#ff8fab", opacity: "0.65" }),
        h("ellipse", { cx: "46.5", cy: "25.4", rx: "2.2", ry: "1.2", fill: "#ff8fab", opacity: "0.65" }),
        // Tiny pink nose + :3 cat mouth
        h("polygon", { points: "35.4,24.4 37.4,24.4 36.4,25.5", fill: "#ff7e9d" }),
        h("path", {
          d: "M 33.8 26.5 Q 35.1 28 36.4 26.4 Q 37.7 28 39 26.5",
          stroke: "#24292f",
          strokeWidth: "1.25",
          strokeLinecap: "round",
          fill: "none",
        }),
      ),
    ),
  );
}
