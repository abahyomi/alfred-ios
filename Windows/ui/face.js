'use strict';
// La cara de Alfred: la misma esfera de luz, los mismos gestos y las mismas manos que en FaceView.swift y FacePose.swift.
// Se dibuja sobre 260 × 220 puntos y se adapta al hueco.
const Face = (() => {
  const fingers = { open: [1, 1, 1, 1, 1], loose: [0.8, 0.75, 0.8, 0.75, 0.65], pointing: [0.35, 1, 0.12, 0.1, 0.1], thumbUp: [1.15, 0.1, 0.1, 0.1, 0.1], precise: [0.55, 0.45, 1, 1, 0.95] };
  const hand = (x, y, rotation, shape, scale = 1) => ({ x, y, rotation, fingers: shape, scale, opacity: 1 });
  const hidden = (x) => ({ x, y: 60, rotation: 0, fingers: [0.3, 0.3, 0.3, 0.3, 0.3], scale: 0.2, opacity: 0 });
  const eye = (height = 29, brow = 0, angle = 0, smile = 0) => ({ height, brow, angle, smile });
  const pose = ({ tilt = 0, lift = 0, stretch = [1, 1], gaze = [0, 0], left = eye(), right = eye(), leftHand = hidden(-60), rightHand = hidden(60) }) =>
    ({ tilt, lift, stretch, gaze, left, right, leftHand, rightHand });

  const poses = {
    // Despierto y tranquilo: mira alrededor, sonríe y de vez en cuando saluda.
    idle: [
      pose({ left: eye(28, -3, -3), right: eye(28, -3, 3) }),
      pose({ tilt: -5, gaze: [-7, -1], left: eye(29, -4, -4), right: eye(30, -4, 3) }),
      pose({ tilt: 5, gaze: [7, -1], left: eye(30, -4, -3), right: eye(29, -4, 4) }),
      pose({ tilt: 4, lift: -3, left: eye(28, -5, -6, 1), right: eye(28, -5, 6, 1) }),
      pose({ tilt: -4, gaze: [3, -7], left: eye(31, -6, -4), right: eye(31, -6, 6) }),
      pose({ tilt: 6, lift: -3, left: eye(29, -5, -6, 1), right: eye(29, -5, 6, 1), rightHand: hand(82, -22, 18, fingers.open) }),
    ],
    // Con la mano en la oreja.
    listening: [
      pose({ tilt: -7, gaze: [3, 0], left: eye(36, -6, -6), right: eye(36, -3, 4), rightHand: hand(74, -4, -24, fingers.loose) }),
      pose({ tilt: 5, lift: 2, gaze: [0, 2], left: eye(33, -3, -4), right: eye(33, -6, 6), rightHand: hand(74, -6, -20, fingers.loose) }),
    ],
    // Con el dedo en la barbilla.
    thinking: [
      pose({ tilt: 6, gaze: [7, -8], left: eye(25, 1, 6), right: eye(29, -7, 8), rightHand: hand(34, 62, -28, fingers.pointing, 0.9) }),
      pose({ tilt: -6, gaze: [-7, -8], left: eye(29, -7, -8), right: eye(25, 1, -6), rightHand: hand(30, 64, -34, fingers.pointing, 0.9) }),
    ],
    speaking: [
      // Abre las manos.
      pose({ stretch: [0.98, 1.03], left: eye(30, -5, -6), right: eye(30, -5, 6), leftHand: hand(-84, 24, -32, fingers.open), rightHand: hand(84, 24, 32, fingers.open) }),
      // Señala hacia arriba.
      pose({ tilt: 5, gaze: [4, -3], left: eye(33, -7, -8), right: eye(27, 0, -6), rightHand: hand(80, -30, 10, fingers.pointing, 1.05) }),
      // Se ríe con las manos en alto.
      pose({ tilt: -6, lift: -6, left: eye(29, -5, -8, 1), right: eye(29, -5, 8, 1), leftHand: hand(-78, -24, -18, fingers.open, 0.95), rightHand: hand(78, -24, 18, fingers.open, 0.95) }),
      // Se encoge de hombros.
      pose({ tilt: 9, lift: 3, gaze: [-5, 0], left: eye(24, 3, 10), right: eye(34, -9, 10), leftHand: hand(-86, 10, -62, fingers.open), rightHand: hand(86, 10, 62, fingers.open) }),
      // Guiña un ojo y levanta el pulgar.
      pose({ tilt: 5, left: eye(31, -6, -5), right: eye(29, 1, 5, 1), rightHand: hand(80, 14, 0, fingers.thumbUp, 1.05) }),
      // Precisa un detalle.
      pose({ tilt: -5, gaze: [0, 3], left: eye(21, 5, 9), right: eye(21, 5, -9), leftHand: hand(-76, 30, 14, fingers.precise) }),
      // Se sorprende.
      pose({ lift: -5, stretch: [0.95, 1.06], left: eye(39, -9, -7), right: eye(39, -9, 7), leftHand: hand(-76, 34, 20, fingers.open, 0.9), rightHand: hand(76, 34, -20, fingers.open, 0.9) }),
      // Saluda.
      pose({ tilt: 7, left: eye(29, -6, -6, 1), right: eye(29, -6, 6, 1), rightHand: hand(82, -26, 18, fingers.open, 1.05) }),
      // Mira a un lado, sin manos.
      pose({ tilt: -8, gaze: [-8, -2], left: eye(29, -4, -4), right: eye(32, -6, 6) }),
    ],
  };
  const pauses = { idle: [2.6, 5], listening: [2.2, 3.2], thinking: [1.6, 2.2], speaking: [1.1, 1.8] };
  const palettes = {
    idle: [[200, 255, 190], [38, 196, 98], [6, 104, 80]], listening: [[150, 236, 255], [46, 134, 255], [38, 56, 214]],
    thinking: [[232, 178, 255], [150, 84, 246], [66, 40, 190]], speaking: [[255, 176, 150], [245, 52, 72], [158, 12, 62]],
  };
  const mouths = { closed: [26, 5], a: [34, 28], e: [37, 17], i: [38, 10], o: [24, 25], u: [16, 15] };
  /** Base, inclinación y longitud del índice al meñique. */
  const digits = [[11, -9, 9, 22], [3.6, -12, 3, 24.6], [-3.8, -11.5, -4, 23.1], [-10.6, -8, -11, 19.4]];
  const radians = Math.PI / 180;

  /** Todos los números de un gesto en una lista, para moverlos a la vez. */
  const flatten = (value) => (typeof value === 'number' ? [value] : Object.values(value).flatMap(flatten));
  const fill = (shape, values) => (typeof shape === 'number' ? values.shift()
    : Array.isArray(shape) ? shape.map((each) => fill(each, values)) : Object.fromEntries(Object.entries(shape).map(([key, each]) => [key, fill(each, values)])));

  return class Face {
    mode = 'idle';
    mouth = 'closed';
    colors = palettes.idle.flat();
    glow = 0.7;
    mouthSize = [...mouths.closed];
    blinkAt = 3;
    changeAt = 0;
    time = 0;

    constructor(canvas) {
      this.canvas = canvas;
      this.context = canvas.getContext('2d');
      this.target = poses.idle[0];
      this.values = flatten(this.target);
      this.speeds = this.values.map(() => 0);
      this.isStill = matchMedia('(prefers-reduced-motion: reduce)');
      new ResizeObserver(() => this.resize()).observe(canvas);
      let previous = performance.now();
      const frame = (now) => {
        const step = Math.min(0.05, (now - previous) / 1000);
        // En reposo basta con la mitad de imágenes.
        if (this.mode !== 'idle' || now - previous > 32) {
          previous = now;
          this.advance(step);
          this.draw();
        }
        requestAnimationFrame(frame);
      };
      requestAnimationFrame(frame);
    }

    resize() {
      const { clientWidth, clientHeight } = this.canvas;
      this.canvas.width = Math.round(clientWidth * devicePixelRatio);
      this.canvas.height = Math.round(clientHeight * devicePixelRatio);
      this.draw();
    }

    setMode(mode) {
      if (mode === this.mode) return;
      this.mode = mode;
      this.changeAt = this.time;
    }

    advance(step) {
      this.time += step;
      if (this.time >= this.changeAt) {
        const options = poses[this.mode].filter((each) => each !== this.target);
        this.target = options[Math.floor(Math.random() * options.length)] ?? this.target;
        const [least, most] = pauses[this.mode];
        this.changeAt = this.time + least + Math.random() * (most - least);
      }
      // Un muelle con un poco de rebote, como el de iOS.
      const goal = flatten(this.target);
      for (let i = 0; i < goal.length; i++) {
        if (this.isStill.matches) {
          this.values[i] = goal[i];
          continue;
        }
        for (let part = 0; part < 2; part++) {
          this.speeds[i] += ((goal[i] - this.values[i]) * 130 - this.speeds[i] * 15) * step / 2;
          this.values[i] += this.speeds[i] * step / 2;
        }
      }
      const toward = (value, end, rate) => value + (end - value) * (1 - Math.exp(-rate * step));
      this.colors = this.colors.map((value, i) => toward(value, palettes[this.mode].flat()[i], 6));
      this.glow = toward(this.glow, this.mode === 'idle' ? 0.7 : 1, 6);
      this.mouthSize = this.mouthSize.map((value, i) => toward(value, mouths[this.mouth][i], 35));
      if (this.time > this.blinkAt + 0.2) this.blinkAt = this.time + 2.5 + Math.random() * 2.5;
    }

    draw() {
      const { context: c, canvas, time } = this;
      const t = this.isStill.matches ? 0 : time;
      const pose = fill(this.target, [...this.values]);
      const color = (index, alpha = 1) => `rgba(${this.colors.slice(index * 3, index * 3 + 3).map(Math.round).join()},${alpha})`;
      const [light, main, dark] = [0, 1, 2];
      c.setTransform(1, 0, 0, 1, 0, 0);
      c.clearRect(0, 0, canvas.width, canvas.height);
      const scale = Math.min(canvas.width / 260, canvas.height / 220);
      c.translate(canvas.width / 2, canvas.height / 2);
      c.scale(scale, scale);

      const within = (action) => { c.save(); action(); c.restore(); };
      const ellipse = (x, y, width, height, angle = 0) => {
        c.beginPath();
        c.ellipse(x, y, Math.max(0, width / 2), Math.max(0, height / 2), angle * radians, 0, 7);
        c.fill();
      };
      const capsule = (x, y, width, height) => {
        c.beginPath();
        c.roundRect(x - width / 2, y - height / 2, width, height, Math.min(width, height) / 2);
        c.fill();
      };
      const arc = (y, width, height, depth, line) => {
        const ends = y + (depth < 0 ? height / 2 : -height / 2);
        c.lineWidth = line;
        c.lineCap = 'round';
        c.beginPath();
        c.moveTo(-width / 2, ends);
        c.quadraticCurveTo(0, ends + depth * height * 2, width / 2, ends);
        c.stroke();
      };
      /** Una mancha difuminada. */
      const blob = (x, y, width, height, paint) => within(() => {
        c.translate(x, y);
        c.scale(width / 2, height / 2);
        const gradient = c.createRadialGradient(0, 0, 0.2, 0, 0, 1.25);
        gradient.addColorStop(0, paint(1));
        gradient.addColorStop(0.5, paint(0.7));
        gradient.addColorStop(1, paint(0));
        c.fillStyle = gradient;
        c.fillRect(-1.3, -1.3, 2.6, 2.6);
      });

      // El resplandor.
      within(() => {
        const size = 1 + 0.04 * Math.sin(t * 3) + (this.mode === 'speaking' ? this.mouthSize[1] * 0.003 : 0);
        c.scale(size, size);
        const gradient = c.createRadialGradient(0, 0, 50, 0, 0, 90);
        gradient.addColorStop(0, color(main, 0.5 * this.glow));
        gradient.addColorStop(1, color(main, 0));
        c.fillStyle = gradient;
        c.fillRect(-90, -90, 180, 180);
      });

      within(() => {
        c.translate(0, pose.lift + 2.2 * Math.sin(t * 2.1));
        c.rotate(pose.tilt * radians);
        c.scale(...pose.stretch);
        // La esfera.
        within(() => {
          c.beginPath();
          c.arc(0, 0, 62, 0, 7);
          c.clip();
          const gradient = c.createRadialGradient(-18.6, -29.8, 0, -18.6, -29.8, 108);
          gradient.addColorStop(0, color(light));
          gradient.addColorStop(0.5, color(main));
          gradient.addColorStop(1, color(dark));
          c.fillStyle = gradient;
          c.fillRect(-62, -62, 124, 124);
          blob(26 * Math.sin(t * 0.9), 46 + 8 * Math.cos(t * 0.7), 116, 48, (alpha) => color(light, alpha * 0.5));
          blob(-30 + 18 * Math.cos(t * 1.1), 20 + 14 * Math.sin(t * 0.8), 52, 36, (alpha) => `rgba(255,255,255,${alpha * 0.16})`);
          c.fillStyle = 'rgba(255,255,255,.45)';
          ellipse(-37, -33, 42, 15, -24);
        });
        c.translate(...pose.gaze);
        c.fillStyle = c.strokeStyle = '#fff';
        const isBlinking = time > this.blinkAt && time < this.blinkAt + 0.14;
        for (const [x, each] of [[-22, pose.left], [22, pose.right]]) {
          within(() => {
            c.translate(x, -10);
            const smile = Math.max(0, Math.min(1, each.smile));
            c.globalAlpha = 1 - smile;
            const height = Math.max(4, each.height);
            capsule(0, 0, height < 8 ? 20 : 16.4, isBlinking ? height * 0.1 : height);
            c.globalAlpha = smile;
            arc(0, 22, 10, -1, 7);
            c.globalAlpha = 0.92;
            c.translate(0, -24 + each.brow);
            c.rotate(each.angle * radians);
            capsule(0, 0, 20, 4.4);
          });
        }
        c.translate(0, 27);
        if (this.mode === 'speaking') {
          const [width, height] = this.mouthSize;
          capsule(0, 0, width, height);
          c.fillStyle = color(main, 0.55);
          ellipse(0, height * 0.22, width * 0.54, height * 0.36);
        } else arc(0, this.mode === 'idle' ? 26 : 22, this.mode === 'idle' ? 8 : 6, 1, 5);
      });

      const sway = Math.sin(t * 5) * 4;
      for (const [each, side, angle] of [[pose.leftHand, 1, sway], [pose.rightHand, -1, -sway]]) {
        if (each.opacity < 0.02) continue;
        within(() => {
          c.globalAlpha = Math.min(1, each.opacity);
          c.translate(each.x, each.y);
          c.rotate((each.rotation + angle) * radians);
          c.scale(side * each.scale, each.scale);
          for (const [growth, paint] of [[1.7, color(dark)], [-1.7, '#fff']]) {
            c.fillStyle = paint;
            const digit = (x, y, turn, length, width) => within(() => {
              c.translate(x, y);
              c.rotate(turn * radians);
              capsule(0, 4 - length / 2, width + growth * 2, length + growth * 2);
            });
            digits.forEach(([x, y, turn, length], i) => digit(x, y, turn, Math.max(5, length * each.fingers[i + 1]) + 4, 8.2));
            // El pulgar sale hacia un lado y, estirado del todo, hacia arriba.
            const thumb = Math.max(0, each.fingers[0]);
            const extra = Math.max(0, thumb - 1);
            digit(13, 6, 58 - extra * 330, 18 * thumb + extra * 70 + 6, 9.2);
            c.beginPath();
            c.roundRect(-16 - growth, -13 - growth, 32 + growth * 2, 30 + growth * 2, 13 + growth);
            c.fill();
          }
        });
      }
    }
  };
})();
