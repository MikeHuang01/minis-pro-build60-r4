import io, sys
def rd(p):
    return io.open(p, encoding='utf-8').read()

jitC = rd('deps/ish/asbestos/guest-arm64/jit.c')
jitH = rd('deps/ish/asbestos/guest-arm64/jit.h')
kernel = rd('src/ios/iSH/ISHKernel.m')
settings = rd('src/ios/Views/Settings/ToolsSettingsView.swift')
fails = 0
def chk(lbl, v):
    global fails
    print(('PASS ' if v else 'FAIL ') + lbl)
    if not v:
        fails += 1
def between(t, a, b):
    i = t.find(a)
    if i < 0: return ''
    j = t.find(b, i + len(a))
    if j < 0: return ''
    return t[i+len(a):j]

chk("jit.c maps at region_capacity", 'map_dual(region_capacity)' in jitC and 'map_jit(region_capacity)' in jitC)
chk("setter declared both", 'void ish_jit_set_region_size(size_t bytes)' in jitC and 'void ish_jit_set_region_size(size_t bytes)' in jitH)
chk("setter band", 'bytes < (1u << 20) || bytes > REGION_SIZE' in jitC)
chk("describe real capacity", '(region_full ? region_capacity : (size_t) region_used) / 1048576.0' in jitC and '(unsigned) (region_capacity >> 20)' in jitC)
chk("kernel clamp", 'if (mb < 16 || mb > 112) mb = 64;' in kernel)
b = between(kernel, 'if (!ish_os_enforces_txm() && [self jitSelfMapAvailable]) {', 'return YES;')
chk("selfmap passes size", 'ish_jit_set_region_size((size_t) mb << 20)' in b)
chk("weak import", 'ish_jit_set_region_size(size_t bytes) __attribute__((weak_import))' in kernel)
chk("footer retired literal gone", '32 MB covers most sessions' not in settings)
chk("footer new sentence", 'The code region uses the size set above' in settings)
chk("picker restart note", 'Applied when Minis next launches' in settings)
chk("single mb decl", kernel.count('NSInteger mb = [[NSUserDefaults standardUserDefaults] integerForKey:@"agent.jit.regionMB"];') == 1)

def balance(s):
    i = 0; n = len(s); par = 0; brk = 0; brack = 0; state = 'code'
    while i < n:
        c = s[i]
        if state == 'code':
            if c == '"': state = 'str'
            elif c == "'": state = 'chr'
            elif c == '/' and i+1 < n and s[i+1] == '/': state = 'line'; i += 1
            elif c == '/' and i+1 < n and s[i+1] == '*': state = 'block'; i += 1
            elif c == '(': par += 1
            elif c == ')': par -= 1
            elif c == '{': brk += 1
            elif c == '}': brk -= 1
        elif state == 'str':
            if c == '\\': i += 1
            elif c == '"': state = 'code'
        elif state == 'chr':
            if c == '\\': i += 1
            elif c == "'": state = 'code'
        elif state == 'line':
            if c == '\n': state = 'code'
        elif state == 'block':
            if c == '*' and i+1 < n and s[i+1] == '/': state = 'code'; i += 1
        i += 1
    return par, brk

p, b2 = balance(jitC)
print("jit.c paren delta", p, "brace delta", b2)
chk("jit.c parentheses balanced", p == 0)
chk("jit.c braces balanced", b2 == 0)

pk, bk = balance(kernel)
print("ISHKernel.m paren delta", pk, "brace delta", bk)
chk("ISHKernel.m paren/brace balanced", pk == 0 and bk == 0)

print("FAILS", fails)
sys.exit(1 if fails else 0)
