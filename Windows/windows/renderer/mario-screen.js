import { React } from "./react.js";

const h = React.createElement;

const LEVELS = [
  { id: "1-1", label: "WORLD 1-1", clearText: "1-1 CLEAR!", kind: "overworld" },
  { id: "1-2", label: "WORLD 1-2", clearText: "1-2 CLEAR!", kind: "underground" },
  { id: "1-3", label: "WORLD 1-3", clearText: "1-3 CLEAR!", kind: "athletic" },
  { id: "2-2", label: "WORLD 2-2", clearText: "2-2 CLEAR!", kind: "underwater" },
  { id: "3-1", label: "WORLD 3-1", clearText: "3-1 CLEAR!", kind: "night" },
  { id: "5-3", label: "WORLD 5-3", clearText: "5-3 CLEAR!", kind: "snow" },
  { id: "8-2", label: "WORLD 8-2", clearText: "8-2 CLEAR!", kind: "fortress" },
  { id: "8-4", label: "WORLD 8-4", clearText: "QUEST CLEAR!", kind: "castle" },
];

function pickRandomLevel(excludeIdx = -1) {
  if (LEVELS.length <= 1) return 0;
  let next = excludeIdx;
  while (next === excludeIdx) {
    next = Math.floor(Math.random() * LEVELS.length);
  }
  return next;
}

// ~24fps pixel-art Super Mario All-Worlds level-clear mini widescreen player
export function MarioMiniScreen({ sceneKey = "" }) {
  const canvasRef = React.useRef(null);
  const [levelIdx, setLevelIdx] = React.useState(() => pickRandomLevel(-1));
  const levelRef = React.useRef(levelIdx);
  const resetRef = React.useRef(0);
  const isFirstMount = React.useRef(true);

  levelRef.current = levelIdx;

  // Pick a random level whenever the user switches tabs/interfaces
  React.useEffect(() => {
    if (isFirstMount.current) {
      isFirstMount.current = false;
      return;
    }
    setLevelIdx((cur) => pickRandomLevel(cur));
    resetRef.current = 1;
  }, [sceneKey]);

  React.useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const W = 180;
    const H = 56;
    const GROUND_Y = 46;
    const CYCLE_DURATION = 11.2;

    let rafId = 0;
    let startTime = performance.now();
    let lastDraw = 0;

    const drawRect = (x, y, w, hh, color) => {
      ctx.fillStyle = color;
      ctx.fillRect(Math.round(x), Math.round(y), Math.round(w), Math.round(hh));
    };

    const drawMario = (x, y, frame, jumping, fireSuit = false) => {
      const mx = Math.round(x);
      const my = Math.round(y);
      const cap = fireSuit ? "#f8fafc" : "#e52521";
      const overalls = fireSuit ? "#e52521" : "#2563eb";
      drawRect(mx + 2, my, 7, 2, cap);
      drawRect(mx + 1, my + 2, 10, 2, cap);
      drawRect(mx + 1, my + 4, 3, 2, "#6b3e1b");
      drawRect(mx + 4, my + 4, 5, 3, "#ffcc99");
      drawRect(mx + 7, my + 4, 1, 2, "#1a1a1a");
      drawRect(mx + 6, my + 6, 4, 1, "#6b3e1b");
      drawRect(mx + 2, my + 7, 7, 3, cap);
      drawRect(mx + 3, my + 8, 5, 4, overalls);
      drawRect(mx + 4, my + 9, 1, 1, "#ffd166");
      drawRect(mx + 7, my + 9, 1, 1, "#ffd166");
      if (jumping) {
        drawRect(mx + 9, my + 4, 2, 3, "#ffcc99");
        drawRect(mx + 1, my + 12, 3, 2, "#6b3e1b");
        drawRect(mx + 7, my + 11, 3, 2, "#6b3e1b");
      } else {
        drawRect(mx + (frame % 2 === 0 ? 8 : 1), my + 8, 2, 2, "#ffcc99");
        if (frame % 2 === 0) {
          drawRect(mx + 1, my + 12, 3, 2, "#6b3e1b");
          drawRect(mx + 7, my + 12, 3, 2, "#6b3e1b");
        } else {
          drawRect(mx + 3, my + 12, 3, 2, "#6b3e1b");
          drawRect(mx + 6, my + 12, 3, 2, "#6b3e1b");
        }
      }
    };

    const drawGoomba = (x, y, squished, step, dark = false) => {
      const gx = Math.round(x);
      const gy = Math.round(y);
      const cap = dark ? "#3b82f6" : "#9c4a1a";
      if (squished) {
        drawRect(gx, gy + 6, 10, 3, cap);
        drawRect(gx + 2, gy + 7, 6, 1, "#ffd7b5");
        return;
      }
      drawRect(gx + 2, gy, 6, 2, cap);
      drawRect(gx + 1, gy + 2, 8, 4, cap);
      drawRect(gx + 2, gy + 3, 2, 2, "#ffffff");
      drawRect(gx + 6, gy + 3, 2, 2, "#ffffff");
      drawRect(gx + 3, gy + 4, 1, 1, "#111111");
      drawRect(gx + 6, gy + 4, 1, 1, "#111111");
      drawRect(gx + 3, gy + 6, 4, 2, "#f6cba4");
      drawRect(gx + (step ? 1 : 2), gy + 8, 3, 1.5, "#1a1a1a");
      drawRect(gx + (step ? 6 : 5), gy + 8, 3, 1.5, "#1a1a1a");
    };

    const drawCheepCheep = (x, y, step) => {
      const fx = Math.round(x);
      const fy = Math.round(y);
      drawRect(fx + 1, fy + 2, 7, 5, "#ef4444");
      drawRect(fx + 8, fy + (step ? 2 : 3), 2, 3, "#fde047"); // tail fin
      drawRect(fx + 2, fy + 3, 2, 2, "#ffffff");
      drawRect(fx + 2, fy + 3, 1, 1, "#0f172a");
      drawRect(fx + 4, fy + 5, 3, 2, "#fde047"); // belly
    };

    const drawBowser = (x, y, step) => {
      const bx = Math.round(x);
      const by = Math.round(y);
      // Spiky green shell
      drawRect(bx + 7, by + 3, 9, 12, "#15803d");
      drawRect(bx + 15, by + 4, 2, 2, "#fef08a");
      drawRect(bx + 16, by + 8, 2, 2, "#fef08a");
      drawRect(bx + 15, by + 12, 2, 2, "#fef08a");
      // Belly & head
      drawRect(bx + 3, by + 5, 5, 10, "#fbbf24");
      drawRect(bx + 1, by, 7, 6, "#22c55e");
      drawRect(bx, by + 2, 3, 2, "#ef4444"); // horn/brow
      drawRect(bx + 2, by + 2, 2, 2, "#ffffff");
      drawRect(bx + 2, by + 2, 1, 1, "#dc2626");
      // Feet
      drawRect(bx + 3, by + 15, 4, 3, "#15803d");
      drawRect(bx + (step ? 8 : 10), by + 15, 4, 3, "#15803d");
    };

    const drawPipe = (x, hPipe, colorMain = "#22c55e", colorDark = "#14532d", colorLight = "#86efac") => {
      const px = Math.round(x);
      const py = GROUND_Y - hPipe;
      drawRect(px - 1, py, 16, 5, colorMain);
      drawRect(px + 1, py + 1, 3, 3, colorLight);
      drawRect(px + 12, py + 1, 2, 3, colorDark);
      drawRect(px + 1, py + 5, 12, hPipe - 5, colorMain);
      drawRect(px + 3, py + 5, 2, hPipe - 5, colorLight);
      drawRect(px + 10, py + 5, 3, hPipe - 5, colorDark);
    };

    const drawQBlock = (x, y, hit, pulse) => {
      const bx = Math.round(x);
      const by = Math.round(y);
      drawRect(bx, by, 10, 10, hit ? "#8b5a2b" : "#f59e0b");
      drawRect(bx + 1, by + 1, 8, 8, hit ? "#71451e" : pulse ? "#fde047" : "#fbbf24");
      if (!hit) {
        drawRect(bx + 3, by + 2, 4, 1.5, "#78350f");
        drawRect(bx + 6, by + 3, 1.5, 2, "#78350f");
        drawRect(bx + 4, by + 5, 2, 1.5, "#78350f");
        drawRect(bx + 4, by + 7, 2, 1.5, "#78350f");
      }
    };

    const drawCastle = (x, stone = "#c2410c", trim = "#9a3412") => {
      const cx = Math.round(x);
      drawRect(cx, GROUND_Y - 22, 26, 22, stone);
      for (let i = 0; i < 5; i++) drawRect(cx + i * 6 - 1, GROUND_Y - 25, 4, 3, trim);
      drawRect(cx + 5, GROUND_Y - 33, 16, 11, stone);
      for (let i = 0; i < 3; i++) drawRect(cx + 5 + i * 6, GROUND_Y - 36, 4, 3, trim);
      drawRect(cx + 9, GROUND_Y - 12, 8, 12, "#0f172a");
      drawRect(cx + 10, GROUND_Y - 14, 6, 3, "#0f172a");
      drawRect(cx + 8, GROUND_Y - 30, 3, 4, "#0f172a");
      drawRect(cx + 15, GROUND_Y - 30, 3, 4, "#0f172a");
    };

    const drawFirework = (cx, cy, progress, color) => {
      if (progress < 0 || progress > 1) return;
      const r = progress * 11;
      ctx.fillStyle = color;
      ctx.globalAlpha = Math.max(0, 1 - progress);
      for (let i = 0; i < 8; i++) {
        const a = (i * Math.PI) / 4;
        ctx.fillRect(Math.round(cx + Math.cos(a) * r), Math.round(cy + Math.sin(a) * r), 2, 2);
      }
      ctx.globalAlpha = 1;
    };

    const renderStandardLevel = (lvl, t) => {
      // Sky / Background per world theme
      const sky = ctx.createLinearGradient(0, 0, 0, GROUND_Y);
      if (lvl.kind === "underground") {
        sky.addColorStop(0, "#05070d");
        sky.addColorStop(1, "#0b1120");
      } else if (lvl.kind === "night" || lvl.kind === "fortress") {
        sky.addColorStop(0, "#090d1f");
        sky.addColorStop(0.6, lvl.kind === "fortress" ? "#3b0764" : "#1e1b4b");
        sky.addColorStop(1, lvl.kind === "fortress" ? "#7f1d1d" : "#312e81");
      } else if (lvl.kind === "snow") {
        sky.addColorStop(0, "#1e3a8a");
        sky.addColorStop(1, "#bae6fd");
      } else if (lvl.kind === "athletic") {
        sky.addColorStop(0, "#0284c7");
        sky.addColorStop(1, "#a5f3fc");
      } else {
        sky.addColorStop(0, "#1d4ed8");
        sky.addColorStop(0.55, "#38bdf8");
        sky.addColorStop(1, "#7dd3fc");
      }
      ctx.fillStyle = sky;
      ctx.fillRect(0, 0, W, H);

      let marioWorldX = 24;
      let marioY = GROUND_Y - 14;
      let jumping = false;
      let hiddenInCastle = false;

      if (t < 8.0) {
        marioWorldX = 24 + (t / 8.0) * 304;
        if (t > 1.5 && t < 2.2) {
          marioY -= Math.sin(((t - 1.5) / 0.7) * Math.PI) * 18;
          jumping = true;
        } else if (t > 3.3 && t < 4.1) {
          marioY -= Math.sin(((t - 3.3) / 0.8) * Math.PI) * 16;
          jumping = true;
        } else if (t > 4.7 && t < 5.7) {
          marioY -= Math.sin(((t - 4.7) / 1.0) * Math.PI) * 24;
          jumping = true;
        } else if (t >= 6.2 && t < 7.1) {
          marioY -= Math.min(3, Math.floor((t - 6.2) / 0.22)) * 5;
        } else if (t >= 7.1) {
          const p = (t - 7.1) / 0.9;
          marioY = GROUND_Y - 14 - 15 - Math.sin(p * Math.PI) * 16 + p * 6;
          jumping = true;
        }
      } else if (t < 9.1) {
        marioWorldX = 326;
        marioY = GROUND_Y - 35 + ((t - 8.0) / 1.1) * 21;
        jumping = true;
      } else if (t < 10.2) {
        marioWorldX = 328 + ((t - 9.1) / 1.1) * 46;
      } else {
        hiddenInCastle = true;
      }

      const camX = Math.max(0, Math.min(250, marioWorldX - 62));

      // World-specific ambient props
      if (lvl.kind === "night" || lvl.kind === "fortress") {
        for (let i = 0; i < 18; i++) {
          const sx = ((i * 29 + 11) % 200) - (camX * 0.15) % 20;
          const sy = 5 + ((i * 13) % 28);
          drawRect(sx, sy, 1.5, 1.5, (Math.floor(t * 3 + i) % 3 === 0) ? "#fde047" : "#e2e8f0");
        }
        drawRect(148 - camX * 0.08, 6, 8, 8, "#fef08a");
      } else if (lvl.kind === "snow") {
        for (let i = 0; i < 20; i++) {
          const sx = (i * 19 + t * 14) % W;
          const sy = (i * 11 + t * 22) % GROUND_Y;
          drawRect(sx, sy, 1.5, 1.5, "#ffffff");
        }
      } else if (lvl.kind !== "underground") {
        for (const cx of [28, 108, 195, 290, 380]) {
          drawRect(cx - camX * 0.45 + 4, 7 + (cx % 7), 10, 4, "rgba(255,255,255,0.85)");
          drawRect(cx - camX * 0.45, 10 + (cx % 7), 18, 4, "rgba(255,255,255,0.92)");
        }
      }

      if (lvl.kind === "underground") {
        // Cavern ceiling bricks
        drawRect(0, 0, W, 6, "#0e7490");
        for (let gx = -(Math.floor(camX) % 10); gx < W; gx += 10) {
          drawRect(gx, 0, 1, 6, "#083344");
        }
      }

      // Ground
      const groundFill =
        lvl.kind === "underground" ? "#0e7490" : lvl.kind === "snow" ? "#cbd5e1" : lvl.kind === "fortress" ? "#475569" : "#b45309";
      const groundTop =
        lvl.kind === "underground" ? "#22d3ee" : lvl.kind === "snow" ? "#ffffff" : lvl.kind === "fortress" ? "#94a3b8" : "#fbbf24";
      drawRect(0, GROUND_Y, W, H - GROUND_Y, groundFill);
      drawRect(0, GROUND_Y, W, 2, groundTop);
      for (let gx = -(Math.floor(camX) % 10); gx < W; gx += 10) {
        drawRect(gx, GROUND_Y + 2, 1, 8, "rgba(0,0,0,0.35)");
      }

      // ? Block + Coin
      const qHit = t >= 1.85;
      const qBump = t >= 1.85 && t < 2.02 ? -3 : 0;
      drawQBlock(96 - camX, 20 + qBump, qHit, Math.floor(t * 4) % 2 === 0);
      if (t >= 1.85 && t < 2.5) {
        const cp = (t - 1.85) / 0.65;
        drawRect(99 - camX, 18 - Math.sin(cp * Math.PI) * 14, 4, 6, "#fde047");
      }

      // Enemy
      const squished = t >= 3.7;
      if (t < 4.6) {
        drawGoomba((squished ? 164 : 182 - Math.min(20, t * 4.8)) - camX, GROUND_Y - 9.5, squished, Math.floor(t * 6) % 2 === 0, lvl.kind === "underground");
      }

      // Pipe or Treetop Platform
      if (lvl.kind === "athletic") {
        drawRect(205 - camX, GROUND_Y - 16, 32, 4, "#fb923c");
        drawRect(218 - camX, GROUND_Y - 12, 6, 12, "#9a3412");
      } else {
        drawPipe(220 - camX, 16);
      }

      // Staircase
      for (let s = 0; s < 4; s++) {
        drawRect(266 + s * 7 - camX, GROUND_Y - (s + 1) * 5, 7, (s + 1) * 5, groundFill);
        drawRect(266 + s * 7 - camX, GROUND_Y - (s + 1) * 5, 7, 1, groundTop);
      }

      // Flagpole + Castle
      const poleX = 330 - camX;
      drawRect(poleX, 8, 2, GROUND_Y - 8, "#e2e8f0");
      drawRect(poleX - 1, 6, 4, 3, "#22c55e");
      const flagDrop = t < 8.0 ? 0 : Math.min(1, (t - 8.0) / 1.05);
      drawRect(poleX - 9, 10 + flagDrop * 24, 9, 6, "#22c55e");
      drawCastle(362 - camX, lvl.kind === "fortress" ? "#475569" : "#c2410c", lvl.kind === "fortress" ? "#334155" : "#9a3412");

      if (!hiddenInCastle) {
        drawMario(marioWorldX - camX, marioY, Math.floor(t * 10), jumping, lvl.kind === "snow" || lvl.kind === "fortress");
      }

      if (t >= 10.15) {
        const fp = t - 10.15;
        drawFirework(350 - camX, 14, fp * 1.4, "#fde047");
        drawFirework(378 - camX, 11, (fp - 0.22) * 1.4, "#ff5c77");
        drawFirework(364 - camX, 17, (fp - 0.44) * 1.4, "#38bdf8");
      }
    };

    const renderUnderwater = (t) => {
      const sea = ctx.createLinearGradient(0, 0, 0, H);
      sea.addColorStop(0, "#0284c7");
      sea.addColorStop(0.65, "#0369a1");
      sea.addColorStop(1, "#0c4a6e");
      ctx.fillStyle = sea;
      ctx.fillRect(0, 0, W, H);

      // Coral & sandy seabed
      drawRect(0, GROUND_Y, W, H - GROUND_Y, "#0f766e");
      drawRect(0, GROUND_Y, W, 2, "#5eead4");

      const marioX = t < 9.2 ? 22 + (t / 9.2) * 280 : 302;
      const marioY =
        t < 9.2
          ? 24 + Math.sin(t * 3.2) * 7
          : 24 + ((t - 9.2) / 2.0) * 10;
      const camX = Math.max(0, Math.min(200, marioX - 58));

      // Rising air bubbles
      for (let i = 0; i < 8; i++) {
        const bx = (i * 27 + 14) % W;
        const by = (GROUND_Y - ((t * 18 + i * 17) % GROUND_Y));
        drawRect(bx, by, 2, 2, "rgba(224,242,254,0.65)");
      }

      // Swimming Cheep-Cheep fish
      for (const fx of [110, 175, 240]) {
        drawCheepCheep(fx - t * 12 - camX * 0.4, 14 + (fx % 18), Math.floor(t * 5) % 2 === 0);
      }

      // Exit pipe at end
      drawPipe(310 - camX, 18, "#22c55e", "#14532d", "#86efac");
      if (t < 10.2) {
        drawMario(marioX - camX, marioY, Math.floor(t * 7), true, false);
      }
    };

    const renderBowserCastle = (t) => {
      const bg = ctx.createLinearGradient(0, 0, 0, H);
      bg.addColorStop(0, "#09050a");
      bg.addColorStop(1, "#2a0810");
      ctx.fillStyle = bg;
      ctx.fillRect(0, 0, W, H);

      // Stone ceiling
      drawRect(0, 0, W, 6, "#475569");
      // Glowing lava pit below bridge
      drawRect(0, 48, W, 8, "#dc2626");
      drawRect(0, 48, W, 2, Math.floor(t * 5) % 2 === 0 ? "#fb923c" : "#fde047");

      // Castle floor (left) + Bridge (x=70..145) + Goal platform (x=145..180)
      drawRect(0, 38, 70, 10, "#475569");
      const axeHit = t >= 7.2;
      const bridgeDrop = axeHit ? Math.min(1, (t - 7.2) / 0.9) : 0;
      if (bridgeDrop < 1) {
        const cols = Math.floor((1 - bridgeDrop) * 15);
        for (let i = 0; i < cols; i++) {
          drawRect(70 + i * 5, 38, 4, 3, "#d97706");
        }
      }
      drawRect(145, 38, 35, 10, "#475569");

      // Spinning Axe!
      if (!axeHit) {
        drawRect(150, 26, 2, 10, "#94a3b8");
        drawRect(148, 24, 6, 4, Math.floor(t * 6) % 2 === 0 ? "#fde047" : "#f59e0b");
      }

      // Bowser on bridge
      const bowserY = axeHit ? 20 + bridgeDrop * 32 : 20 + Math.sin(t * 4) * 1.5;
      if (bowserY < 50) {
        drawBowser(114, bowserY, Math.floor(t * 5) % 2 === 0);
        if (!axeHit && Math.floor(t * 2) % 2 === 0) {
          drawRect(98 - ((t * 40) % 28), 24, 7, 3, "#fb923c");
        }
      }

      // Mario leaps over Bowser to hit the axe!
      let marioX = 16;
      let marioY = 24;
      let jumping = false;
      if (t < 4.5) {
        marioX = 16 + (t / 4.5) * 76;
      } else if (t < 7.2) {
        const p = (t - 4.5) / 2.7;
        marioX = 92 + p * 56;
        marioY = 24 - Math.sin(p * Math.PI) * 20;
        jumping = true;
      } else {
        marioX = Math.min(164, 148 + (t - 7.2) * 8);
      }
      drawMario(marioX, marioY, Math.floor(t * 9), jumping, true);

      // Toad / Princess celebration
      if (axeHit) {
        drawRect(168, 26, 6, 12, "#ec4899");
        drawRect(169, 24, 4, 3, "#fde047");
      }
    };

    const render = (now) => {
      rafId = requestAnimationFrame(render);
      if (document.hidden || now - lastDraw < 40) return;
      lastDraw = now;
      if (resetRef.current > 0) {
        startTime = now;
        resetRef.current = 0;
      }
      const lvl = LEVELS[levelRef.current] || LEVELS[0];
      const t = ((now - startTime) / 1000) % CYCLE_DURATION;

      if (lvl.kind === "underwater") renderUnderwater(t);
      else if (lvl.kind === "castle") renderBowserCastle(t);
      else renderStandardLevel(lvl, t);

      // HUD Label
      if (t >= 9.6) {
        ctx.fillStyle = "#ffffff";
        ctx.font = "bold 7px monospace";
        ctx.fillText(lvl.clearText, 112, 12);
      } else {
        ctx.fillStyle = "rgba(255,255,255,0.86)";
        ctx.font = "bold 6.5px monospace";
        ctx.fillText(lvl.label, 6, 9);
      }
    };

    rafId = requestAnimationFrame(render);
    return () => cancelAnimationFrame(rafId);
  }, []);

  const currentLvl = LEVELS[levelIdx] || LEVELS[0];

  return h(
    "button",
    {
      type: "button",
      className: "mario-mini-screen",
      onClick: (e) => {
        e.stopPropagation();
        setLevelIdx((cur) => pickRandomLevel(cur));
        resetRef.current = 1;
      },
      "aria-label": `超级马里奥 ${currentLvl.label} 通关小屏（点击随机换关）`,
    },
    h("canvas", {
      ref: canvasRef,
      width: 180,
      height: 56,
      className: "mario-canvas",
    }),
    h("span", { className: "mario-crt-glass" }),
  );
}
