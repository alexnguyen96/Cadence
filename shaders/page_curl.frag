#version 460 core

// SPDX-License-Identifier: GPL-3.0-or-later
// From Absorb, https://github.com/pounat/absorb, copyright its authors.
// Changed for Cadence in December 2026: the back can carry the next page, and a
// page may turn around the middle of a spread.

#include <flutter/runtime_effect.glsl>

// The page rolls over a cylinder lying across it. Before the cylinder the
// page lies flat; on it the page climbs round, front first and then its
// back; past the top the turned part lies flat again, face down.
//
// Everything is measured from the spine: to the right of it lies the page that
// turns, to the left the one it lands on.

uniform vec2 uSize;     // of the page that turns
uniform vec4 uPaper;    // the colour of the paper
uniform vec2 uSpine;    // where the page's top left corner is on the canvas
uniform vec2 uAxis;     // a point on the line where the page leaves the table
uniform vec2 uDir;      // unit vector across that line, toward the lifted side
uniform float uRadius;
uniform float uHasBack; // the back has a page of its own
uniform sampler2D uTop;
uniform sampler2D uUnder;
uniform sampler2D uBack;

out vec4 fragColor;

const float PI = 3.14159265;

vec4 topAt(vec2 p) {
  return texture(uTop, clamp(p / uSize, 0.0, 1.0));
}

vec4 underAt(vec2 p) {
  return texture(uUnder, clamp(p / uSize, 0.0, 1.0));
}

// How far outside the page a point is; negative inside.
float outside(vec2 q) {
  vec2 d = max(-q, q - uSize);
  return max(d.x, d.y);
}

float cover(vec2 q) {
  return clamp(0.5 - outside(q), 0.0, 1.0);
}

vec4 shade(vec4 base, float dark) {
  return vec4(base.rgb * (1.0 - dark), dark + base.a * (1.0 - dark));
}

// The back of the page: the page that follows, or this one's print showing
// through faintly.
vec4 backAt(vec2 q, float light) {
  vec3 c;
  if (uHasBack > 0.5) {
    c = texture(uBack, clamp(vec2(1.0 - q.x / uSize.x, q.y / uSize.y), 0.0, 1.0)).rgb;
  } else {
    c = mix(topAt(q).rgb, uPaper.rgb, 0.88);
  }
  return vec4(c * light, 1.0);
}

void main() {
  vec2 p = FlutterFragCoord().xy - uSpine;
  float r = max(uRadius, 0.5);
  float d = dot(p - uAxis, uDir);

  // Left of the spine lies the other page, which is painted already.
  bool here = p.x >= 0.0;
  vec4 color = here ? underAt(p) : vec4(0.0);

  if (d > 0.0) {
    // The page below the curl, in the shadow of the roll.
    vec2 crest = p + uDir * (r * PI * 0.5 - d);
    float there = 1.0 - smoothstep(-2.0, 28.0, outside(crest));
    float fall = exp(-max(d - r, 0.0) / (r * 0.9 + 8.0));
    color = shade(color, 0.34 * fall * there);
  } else if (here) {
    color = topAt(p);
  }

  if (d < 0.0) {
    // The turned part lying on the flat page, and the shadow round it.
    float s = PI * r - d;
    vec2 q = p + uDir * (s - d);
    float lift = 1.0 - smoothstep(0.0, 26.0, outside(q - uDir * 4.0));
    color = shade(color, 0.26 * lift);
    float light = mix(0.97, 1.0, smoothstep(0.0, r, s - PI * r));
    float c = cover(q);
    color = mix(color, backAt(q, light), c);
  } else if (d <= r) {
    float theta = asin(clamp(d / r, 0.0, 1.0));
    float edge = clamp(r - d, 0.0, 1.0);
    // Going up the near side, still face up.
    vec2 q1 = p + uDir * (r * theta - d);
    float rise = theta / (PI * 0.5);
    vec4 front = topAt(q1);
    front.rgb *= 1.0 - 0.24 * pow(rise, 2.5);
    color = mix(color, front, cover(q1) * edge);
    // Coming over the top, face down.
    vec2 q2 = p + uDir * (r * (PI - theta) - d);
    float t = 1.0 - rise;
    float light = mix(0.70, 0.97, smoothstep(0.0, 0.7, t));
    light += 0.05 * exp(-pow((t - 0.55) / 0.22, 2.0)) * (1.0 - smoothstep(0.75, 1.0, t));
    color = mix(color, backAt(q2, light), cover(q2) * edge);
  }

  fragColor = color;
}
