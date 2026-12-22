/* libutil.c - Shared library (ET_DYN/.so) with pure helper functions.
 *
 * Counterpart to dcalc.c: the app links against it with DT_NEEDED + PLT/GOT
 * and the emulator resolves the symbols at runtime (real dynamic imports).
 * Build:
 *   ./build-elf.sh res/apps/src/libutil.c -shared -o res/apps/dist/libutil.so
 */
int add(int a, int b) { return a + b; }
int sub(int a, int b) { return a - b; }
int mul(int a, int b) { return a * b; }
int pw2(int n) { return 1 << n; }

int sum5(int a, int b, int c, int d, int e) { return a + b + c + d + e; }

unsigned int rotl(unsigned int v, int n)
{
    n &= 31;
    if (n == 0) { return v; }
    return (v << n) | (v >> (32 - n));
}
int triple(int x) { return x * 3; }
int fib(int n) { if (n < 2) { return n; } return fib(n - 1) + fib(n - 2); }
int counter = 0;
int bump(void) { counter = counter + 1; return counter; }
