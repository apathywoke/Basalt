// Вычисления, похожие на игровые: векторы, матрицы, решение контактов, сравнения, целые числа.
typedef struct { float x, y; } vec2; typedef struct { float m[16]; } mat4;
typedef struct { vec2 p, v; float angle, spin, mass, inertia; int hits; } body;
#define COUNT 64
#define FN static __attribute__((noinline))
FN float vlength(const vec2 *a) { return __builtin_sqrtf(a->x * a->x + a->y * a->y); }
FN void normalize(vec2 *a) { float l = vlength(a); if (l > 1e-6f) { a->x /= l; a->y /= l; } else { a->x = 1; a->y = 0; } }
FN void multiply(mat4 *r, const mat4 *a, const mat4 *b) {
    for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) { float s = 0; for (int k = 0; k < 4; k++) s += a->m[i * 4 + k] * b->m[k * 4 + j]; r->m[i * 4 + j] = s; }
}
FN float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }
FN int solve(body *a, body *b, double dt) {
    vec2 n = {b->p.x - a->p.x, b->p.y - a->p.y};
    float d = vlength(&n), want = 1.5f;
    if (d >= want) return 0;
    normalize(&n);
    float rv = (b->v.x - a->v.x) * n.x + (b->v.y - a->v.y) * n.y, im = 1 / a->mass + 1 / b->mass;
    if (rv < 0) {
        float j = -(1 + 0.3f) * rv / im;
        a->v.x -= j * n.x / a->mass; a->v.y -= j * n.y / a->mass; b->v.x += j * n.x / b->mass; b->v.y += j * n.y / b->mass;
        a->spin += (float)(j * dt) * a->inertia; b->spin -= (float)(j * dt) * b->inertia;
    }
    float push = clampf((want - d) * 0.4f, 0, 0.2f) / im;
    a->p.x -= push * n.x / a->mass; a->p.y -= push * n.y / a->mass; b->p.x += push * n.x / b->mass; b->p.y += push * n.y / b->mass;
    a->hits++; b->hits += (int)(d * 10);
    return 1;
}
FN double integrate(body *w, int n, double dt) {
    double energy = 0;
    for (int i = 0; i < n; i++) {
        body *b = &w[i];
        b->v.y -= 9.81f * (float)dt; b->p.x += b->v.x * (float)dt; b->p.y += b->v.y * (float)dt; b->angle += b->spin * (float)dt;
        if (b->p.y < 0) { b->p.y = -b->p.y; b->v.y = -b->v.y * 0.6f; }
        if (b->p.x < 0 || b->p.x > 20) { b->v.x = -b->v.x; b->p.x = clampf(b->p.x, 0, 20); }
        while (b->angle > 6.2831853f) b->angle -= 6.2831853f;
        while (b->angle < 0) b->angle += 6.2831853f;
        energy += 0.5 * b->mass * (b->v.x * b->v.x + b->v.y * b->v.y);
    }
    return energy;
}
FN double simulate(body *w, int steps) {
    double e = 0; int hits = 0;
    for (int i = 0; i < COUNT; i++) w[i] = (body){{(float)(i % 8) * 1.4f + 2, (float)(i / 8) * 1.3f + 1}, {(float)(i % 5) - 2, (float)(i % 3)}, 0, (float)(i % 4) - 1.5f, 1 + (float)(i % 3), 0.5f, 0};
    for (int s = 0; s < steps; s++) { e = integrate(w, COUNT, 1.0 / 60); for (int i = 0; i < COUNT; i++) for (int j = i + 1; j < COUNT; j++) hits += solve(&w[i], &w[j], 1.0 / 60); }
    return e + hits;
}
FN double matrices(int n) {
    mat4 a, b, r; double s = 0;
    for (int i = 0; i < 16; i++) { a.m[i] = (float)(i % 5) * 0.25f; b.m[i] = (float)(i % 3) * 0.5f - 0.3f; }
    for (int i = 0; i < n; i++) { multiply(&r, &a, &b); a.m[i & 15] = r.m[(i + 5) & 15] * 0.01f; s += r.m[i & 15]; }
    return s;
}
