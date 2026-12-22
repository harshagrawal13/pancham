// One plucked tanpura string: a stiff, lossy string solved by finite differences, whose one-sided
// curved bridge (jivari) turns the pluck into the falling shimmer. Used by build_tanpura.py.
//   tanpura_string <hz> <seconds> <pluck amplitude> <pluck position 0-1> <out.f32>
//                  <inharmonicity> <loss 1/s> <bridge position> <bridge gap>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 10) return 2;
    double f0 = atof(argv[1]), seconds = atof(argv[2]), amp = atof(argv[3]), at = atof(argv[4]);
    double B = atof(argv[6]), s0 = atof(argv[7]), bridge = atof(argv[8]), gap = atof(argv[9]);
    const double s1 = 0.00005, halfWidth = 0.004, curvature = 1;
    const int over = 4;
    double sr = 44100.0 * over, k = 1 / sr, c = 2 * f0;
    double kap2 = B * c * c / (M_PI * M_PI), q = c * c * k * k + 4 * s1 * k;
    double h = sqrt((q + sqrt(q * q + 16 * kap2 * k * k)) / 2);
    int N = (int)(1 / h);
    h = 1.0 / N;
    double lam2 = c * c * k * k / (h * h), mu2 = kap2 * k * k / (h * h * h * h);
    double d = 1 / (1 + s0 * k), z = 2 * s1 * k / (h * h);
    double *u = calloc(N + 3, 8), *p = calloc(N + 3, 8), *n = calloc(N + 3, 8), *floor_ = malloc((N + 3) * 8);
    for (int i = 0; i <= N; i++) {
        double x = i * h - bridge;
        floor_[i] = fabs(x) <= halfWidth + 1e-9 ? -gap - curvature * x * x : -1;
    }
    FILE *f = fopen(argv[5], "wb");
    if (!f) return 1;
    int finger = (int)(at * N), pull = (int)(.004 * sr), steps = (int)(seconds * sr);
    double sum = 0;
    for (int t = 0; t < steps; t++) {
        for (int i = 1; i < N; i++) {
            double um2 = i > 1 ? u[i - 2] : -u[1], up2 = i < N - 1 ? u[i + 2] : -u[N - 1];
            double lap = u[i + 1] - 2 * u[i] + u[i - 1], was = p[i + 1] - 2 * p[i] + p[i - 1];
            n[i] = d * (2 * u[i] - (1 - s0 * k) * p[i] + lam2 * lap
                        - mu2 * (up2 - 4 * u[i + 1] + 6 * u[i] - 4 * u[i - 1] + um2) + z * (lap - was));
        }
        if (t < pull) {  // the finger draws the string aside, then lets go
            double e = amp * .5 * (1 - cos(M_PI * t / pull)) - n[finger];
            for (int j = -6; j <= 6; j++) n[finger + j] += e * .5 * (1 + cos(M_PI * j / 7.));
        }
        for (int i = 1; i * h <= bridge + halfWidth + h && i < N; i++)
            if (n[i] < floor_[i]) n[i] = floor_[i];
        sum += n[1] / h;  // force on the bridge
        if (t % over == over - 1) {
            float o = (float)(sum / over);
            fwrite(&o, 4, 1, f);
            sum = 0;
        }
        double *swap = p; p = u; u = n; n = swap;
    }
    fclose(f);
    return 0;
}
