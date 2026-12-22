//! Ejecuta los reproductores de sonido originales (x86 y 68000), anota lo que escriben en los chips y lo convierte en muestras.
//! Lo compila y lo llama chips.py. Los procesadores hacen solo lo que usa código normal: ni excepciones, ni BCD, ni ciclos.
#![allow(clippy::missing_safety_doc)]

pub const DONE: i32 = 0; // llegó a la dirección de parada
pub const TRAP: i32 = 1; // int n / trap #n / línea F, en `arg`
pub const LIMIT: i32 = 2;
pub const UNKNOWN: i32 = 3;

/// Estado compartido con Python (mismo orden que chips.Cpu).
#[repr(C)]
pub struct Cpu {
    pub r: [u32; 16],  // x86: ax cx dx bx sp bp si di; 68000: d0-d7 a0-a7
    pub seg: [u32; 6], // es cs ss ds fs gs
    pub ip: u32,
    pub fl: u32,
    pub stop: u32,
    pub arg: u32,
    pub time: u32, // microsegundos al entrar
    pub nanos: u32, // lo que se cuenta por instrucción
    pub lo: u32, // escrituras en [lo, hi) de memoria: van al registro
    pub hi: u32,
    pub mode32: u32,
    pub logged: u32,
    pub mem: *mut u8,
    pub size: u32,
    pub cap: u32,
    pub log: *mut [u32; 3], // (microsegundo, puerto o dirección, byte)
    pub ports: *const u8,   // lo que devuelve cada puerto
    pub bases: *const u32,  // base de cada selector; nulo en modo real
}

impl Cpu {
    fn put(&mut self, steps: u64, at: u32, v: u32) {
        assert!(self.logged < self.cap, "registro lleno");
        let t = self.time + (steps * self.nanos as u64 / 1000) as u32;
        unsafe { *self.log.add(self.logged as usize) = [t, at, v & 255] };
        self.logged += 1;
    }
}

// ---------------------------------------------------------------- x86

const CF: u32 = 1;
const PF: u32 = 4;
const AF: u32 = 16;
const ZF: u32 = 64;
const SF: u32 = 128;
const DF: u32 = 1024;
const OF: u32 = 2048;
const ES: usize = 0;
const CS: usize = 1;
const SS: usize = 2;
const DS: usize = 3;

struct X86<'a> {
    c: &'a mut Cpu,
    base: [u32; 6],
    steps: u64,
    over: Option<usize>,
    o32: bool,
    a32: bool,
}

#[derive(Clone, Copy)]
enum Loc {
    Reg(usize),
    Mem(u32),
}

fn mask(n: u32) -> u32 {
    if n == 4 { !0 } else { (1 << (8 * n)) - 1 }
}
fn top(n: u32) -> u32 {
    1 << (8 * n - 1)
}
fn sext(v: u32, n: u32) -> u32 {
    let s = 32 - 8 * n;
    (((v << s) as i32) >> s) as u32
}

impl X86<'_> {
    fn rb(&self, a: u32) -> u32 {
        assert!(a < self.c.size, "x86: lectura en {a:#x}, ip {:#x}", self.c.ip);
        unsafe { *self.c.mem.add(a as usize) as u32 }
    }
    fn rd(&self, a: u32, n: u32) -> u32 {
        (0..n).fold(0, |v, i| v | self.rb(a.wrapping_add(i)) << (8 * i))
    }
    fn wr(&mut self, a: u32, v: u32, n: u32) {
        for i in 0..n {
            let (at, b) = (a.wrapping_add(i), v >> (8 * i));
            assert!(at < self.c.size, "x86: escritura en {at:#x}, ip {:#x}", self.c.ip);
            if at >= self.c.lo && at < self.c.hi {
                self.c.put(self.steps, at, b);
            }
            unsafe { *self.c.mem.add(at as usize) = b as u8 };
        }
    }
    fn setseg(&mut self, s: usize, v: u32) {
        self.c.seg[s] = v & 0xFFFF;
        self.base[s] = if self.c.bases.is_null() { (v & 0xFFFF) << 4 } else { unsafe { *self.c.bases.add((v as usize & 0xFFFF) >> 3) } };
    }
    fn fetch(&mut self, n: u32) -> u32 {
        let v = self.rd(self.base[CS].wrapping_add(self.c.ip), n);
        self.c.ip = self.c.ip.wrapping_add(n);
        if self.c.mode32 == 0 { self.c.ip &= 0xFFFF }
        v
    }
    fn reg(&self, i: usize, n: u32) -> u32 {
        if n == 1 { self.c.r[i & 3] >> (if i > 3 { 8 } else { 0 }) & 255 } else { self.c.r[i] & mask(n) }
    }
    fn setreg(&mut self, i: usize, v: u32, n: u32) {
        match n {
            1 => {
                let s = if i > 3 { 8 } else { 0 };
                self.c.r[i & 3] = self.c.r[i & 3] & !(255 << s) | (v & 255) << s
            }
            2 => self.c.r[i] = self.c.r[i] & 0xFFFF_0000 | v & 0xFFFF,
            _ => self.c.r[i] = v,
        }
    }
    fn get(&self, l: Loc, n: u32) -> u32 {
        match l { Loc::Reg(i) => self.reg(i, n), Loc::Mem(a) => self.rd(a, n) }
    }
    fn set(&mut self, l: Loc, v: u32, n: u32) {
        match l { Loc::Reg(i) => self.setreg(i, v, n), Loc::Mem(a) => self.wr(a, v, n) }
    }
    fn push(&mut self, v: u32, n: u32) {
        let sp = self.c.r[4].wrapping_sub(n);
        if self.c.mode32 == 0 { self.setreg(4, sp, 2) } else { self.c.r[4] = sp }
        let a = self.base[SS].wrapping_add(if self.c.mode32 == 0 { sp & 0xFFFF } else { sp });
        self.wr(a, v, n)
    }
    fn pop(&mut self, n: u32) -> u32 {
        let sp = self.c.r[4];
        let v = self.rd(self.base[SS].wrapping_add(if self.c.mode32 == 0 { sp & 0xFFFF } else { sp }), n);
        if self.c.mode32 == 0 { self.setreg(4, sp.wrapping_add(n), 2) } else { self.c.r[4] = sp.wrapping_add(n) }
        v
    }
    /// (registro, operando, desplazamiento sin la base)
    fn modrm(&mut self) -> (usize, Loc, u32) {
        let m = self.fetch(1) as usize;
        let (md, rg, rm) = (m >> 6, m >> 3 & 7, m & 7);
        if md == 3 {
            return (rg, Loc::Reg(rm), 0);
        }
        let (mut off, mut s) = (0u32, DS);
        if self.a32 {
            let mut b = rm;
            if rm == 4 {
                let sib = self.fetch(1) as usize;
                if sib >> 3 & 7 != 4 { off = self.c.r[sib >> 3 & 7] << (sib >> 6) }
                b = sib & 7;
            }
            if b == 5 && md == 0 { off = off.wrapping_add(self.fetch(4)) } else {
                off = off.wrapping_add(self.c.r[b]);
                if b == 4 || b == 5 { s = SS }
            }
            match md { 1 => off = off.wrapping_add(sext(self.fetch(1), 1)), 2 => off = off.wrapping_add(self.fetch(4)), _ => {} }
        } else {
            let r = &self.c.r;
            let (bx, bp, si, di) = (r[3], r[5], r[6], r[7]);
            if rm == 6 && md == 0 { off = self.fetch(2) } else {
                off = [bx.wrapping_add(si), bx.wrapping_add(di), bp.wrapping_add(si), bp.wrapping_add(di), si, di, bp, bx][rm];
                if matches!(rm, 2 | 3 | 6) { s = SS }
            }
            match md { 1 => off = off.wrapping_add(sext(self.fetch(1), 1)), 2 => off = off.wrapping_add(self.fetch(2)), _ => {} }
            off &= 0xFFFF;
        }
        (rg, Loc::Mem(self.base[self.over.unwrap_or(s)].wrapping_add(off)), off)
    }
    fn flag(&mut self, f: u32, on: bool) {
        if on { self.c.fl |= f } else { self.c.fl &= !f }
    }
    fn szp(&mut self, v: u32, n: u32) {
        self.flag(ZF, v & mask(n) == 0);
        self.flag(SF, v & top(n) != 0);
        self.flag(PF, (v & 255).count_ones() % 2 == 0);
    }
    fn alu(&mut self, op: usize, a: u32, b: u32, n: u32) -> u32 {
        let carry = (matches!(op, 2 | 3) && self.c.fl & CF != 0) as u64;
        let m = mask(n);
        let r = match op {
            0 | 2 => {
                let w = a as u64 + b as u64 + carry;
                self.flag(CF, w > m as u64);
                self.flag(OF, !(a ^ b) & (a ^ w as u32) & top(n) != 0);
                w as u32
            }
            3 | 5 | 7 => {
                let w = (a as u64).wrapping_sub(b as u64 + carry);
                self.flag(CF, b as u64 + carry > a as u64);
                self.flag(OF, (a ^ b) & (a ^ w as u32) & top(n) != 0);
                w as u32
            }
            _ => {
                self.flag(CF | OF, false);
                match op { 1 => a | b, 4 => a & b, _ => a ^ b }
            }
        } & m;
        self.flag(AF, (a ^ b ^ r) & 16 != 0);
        self.szp(r, n);
        r
    }
    fn shift(&mut self, op: usize, mut v: u32, count: u32, n: u32) -> u32 {
        let (bits, m, t) = (8 * n, mask(n), top(n));
        for _ in 0..count & 31 {
            let c = self.c.fl & CF;
            let (out, r) = match op {
                0 => (v & t != 0, v << 1 | v >> (bits - 1)),
                1 => (v & 1 != 0, v >> 1 | v << (bits - 1)),
                2 => (v & t != 0, v << 1 | c),
                3 => (v & 1 != 0, v >> 1 | if c != 0 { t } else { 0 }),
                4 | 6 => (v & t != 0, v << 1),
                5 => (v & 1 != 0, v >> 1),
                _ => (v & 1 != 0, v >> 1 | v & t),
            };
            self.flag(CF, out);
            self.flag(OF, (r ^ v) & t != 0);
            v = r & m;
        }
        if op > 3 && count & 31 != 0 { self.szp(v, n) }
        v
    }
    fn cond(&self, k: u32) -> bool {
        let f = |b| self.c.fl & b != 0;
        let v = match k >> 1 {
            0 => f(OF),
            1 => f(CF),
            2 => f(ZF),
            3 => f(CF) || f(ZF),
            4 => f(SF),
            5 => f(PF),
            6 => f(SF) != f(OF),
            _ => f(ZF) || f(SF) != f(OF),
        };
        v != (k & 1 != 0)
    }
    fn jump(&mut self, to: u32) {
        self.c.ip = if self.o32 { to } else { to & 0xFFFF }
    }
    fn port_in(&self, p: u32, n: u32) -> u32 {
        (0..n).fold(0, |v, i| v | unsafe { *self.c.ports.add((p + i) as usize & 0xFFFF) as u32 } << (8 * i))
    }
    fn string(&mut self, op: u32, n: u32, rep: Option<bool>) {
        let am = if self.a32 { !0 } else { 0xFFFF };
        let d = if self.c.fl & DF != 0 { 0u32.wrapping_sub(n) } else { n };
        let sb = self.base[self.over.unwrap_or(DS)];
        loop {
            if rep.is_some() {
                if self.c.r[1] & am == 0 { break }
                self.c.r[1] = self.c.r[1] & !am | self.c.r[1].wrapping_sub(1) & am;
            }
            let (s, t) = (sb.wrapping_add(self.c.r[6] & am), self.base[ES].wrapping_add(self.c.r[7] & am));
            match op {
                0xA4 => { let v = self.rd(s, n); self.wr(t, v, n) }
                0xA6 => { let (a, b) = (self.rd(s, n), self.rd(t, n)); self.alu(7, a, b, n); }
                0xAA => { let v = self.reg(0, n); self.wr(t, v, n) }
                0xAC => { let v = self.rd(s, n); self.setreg(0, v, n) }
                _ => { let (a, b) = (self.reg(0, n), self.rd(t, n)); self.alu(7, a, b, n); }
            }
            if matches!(op, 0xA4 | 0xA6 | 0xAC) { self.c.r[6] = self.c.r[6] & !am | self.c.r[6].wrapping_add(d) & am }
            if op != 0xAC { self.c.r[7] = self.c.r[7] & !am | self.c.r[7].wrapping_add(d) & am }
            match rep {
                None => break,
                Some(z) if matches!(op, 0xA6 | 0xAE) && (self.c.fl & ZF != 0) != z => break,
                _ => {}
            }
        }
    }

    fn run(&mut self, max: u64) -> i32 {
        for s in 0..6 { self.setseg(s, self.c.seg[s]) }
        let wide = self.c.mode32 != 0;
        while self.steps < max {
            if self.c.ip == self.c.stop { return DONE }
            let start = self.c.ip;
            self.steps += 1;
            self.over = None;
            (self.o32, self.a32) = (wide, wide);
            let mut rep = None;
            let op = loop {
                match self.fetch(1) {
                    0x26 => self.over = Some(ES),
                    0x2E => self.over = Some(CS),
                    0x36 => self.over = Some(SS),
                    0x3E => self.over = Some(DS),
                    0x64 => self.over = Some(4),
                    0x65 => self.over = Some(5),
                    0x66 => self.o32 = !wide,
                    0x67 => self.a32 = !wide,
                    0xF2 => rep = Some(false),
                    0xF3 => rep = Some(true),
                    0xF0 => {}
                    b => break b,
                }
            };
            let v = if self.o32 { 4 } else { 2 }; // ancho de palabra
            let n = if op & 1 == 0 { 1 } else { v };
            match op {
                0x00..=0x3F if op & 7 < 6 => {
                    let k = op as usize >> 3;
                    let (to, a, b) = match op & 7 {
                        0 | 1 => { let (r, l, _) = self.modrm(); (l, self.get(l, n), self.reg(r, n)) }
                        2 | 3 => { let (r, l, _) = self.modrm(); (Loc::Reg(r), self.reg(r, n), self.get(l, n)) }
                        _ => { let i = self.fetch(n); (Loc::Reg(0), self.reg(0, n), i) }
                    };
                    let x = self.alu(k, a, b, n);
                    if k != 7 { self.set(to, x, n) }
                }
                0x06 | 0x0E | 0x16 | 0x1E => { let s = self.c.seg[op as usize >> 3]; self.push(s, v) }
                0x07 | 0x17 | 0x1F => { let s = self.pop(v); self.setseg(op as usize >> 3, s) }
                0x40..=0x4F => {
                    let (r, c) = (op as usize & 7, self.c.fl & CF);
                    let x = self.alu(if op < 0x48 { 0 } else { 5 }, self.reg(r, v), 1, v);
                    self.flag(CF, c != 0);
                    self.setreg(r, x, v)
                }
                0x50..=0x57 => { let x = self.reg(op as usize & 7, v); self.push(x, v) }
                0x58..=0x5F => { let x = self.pop(v); self.setreg(op as usize & 7, x, v) }
                0x60 => { let sp = self.reg(4, v); for i in 0..8 { let x = if i == 4 { sp } else { self.reg(i, v) }; self.push(x, v) } }
                0x61 => for i in (0..8).rev() { let x = self.pop(v); if i != 4 { self.setreg(i, x, v) } },
                0x68 => { let x = self.fetch(v); self.push(x, v) }
                0x6A => { let x = sext(self.fetch(1), 1); self.push(x, v) }
                0x69 | 0x6B => {
                    let (r, l, _) = self.modrm();
                    let b = if op == 0x69 { self.fetch(v) } else { sext(self.fetch(1), 1) };
                    self.imul(r, l, b, v)
                }
                0x70..=0x7F => { let d = sext(self.fetch(1), 1); if self.cond(op & 15) { let t = self.c.ip.wrapping_add(d); self.jump(t) } }
                0x80..=0x83 => {
                    let (k, l, _) = self.modrm();
                    let b = if op == 0x81 { self.fetch(v) } else { sext(self.fetch(1), 1) & mask(n) };
                    let x = self.alu(k, self.get(l, n), b, n);
                    if k != 7 { self.set(l, x, n) }
                }
                0x84 | 0x85 => { let (r, l, _) = self.modrm(); self.alu(4, self.get(l, n), self.reg(r, n), n); }
                0x86 | 0x87 => { let (r, l, _) = self.modrm(); let (a, b) = (self.get(l, n), self.reg(r, n)); self.set(l, b, n); self.setreg(r, a, n) }
                0x88 | 0x89 => { let (r, l, _) = self.modrm(); let x = self.reg(r, n); self.set(l, x, n) }
                0x8A | 0x8B => { let (r, l, _) = self.modrm(); let x = self.get(l, n); self.setreg(r, x, n) }
                0x8C => { let (r, l, _) = self.modrm(); let x = self.c.seg[r]; self.set(l, x, if matches!(l, Loc::Reg(_)) { v } else { 2 }) }
                0x8E => { let (r, l, _) = self.modrm(); let x = self.get(l, 2); self.setseg(r, x) }
                0x8D => { let (r, _, off) = self.modrm(); self.setreg(r, off, v) }
                0x8F => { let x = self.pop(v); let (_, l, _) = self.modrm(); self.set(l, x, v) }
                0x90..=0x97 => { let r = op as usize & 7; let (a, b) = (self.reg(0, v), self.reg(r, v)); self.setreg(0, b, v); self.setreg(r, a, v) }
                0x98 => { let x = sext(self.reg(0, v / 2), v / 2); self.setreg(0, x, v) }
                0x99 => { let x = if self.reg(0, v) & top(v) != 0 { !0 } else { 0 }; self.setreg(2, x, v) }
                0x9A => {
                    let (off, s, cs, ip) = (self.fetch(v), self.fetch(2), self.c.seg[CS], self.c.ip);
                    self.push(cs, v);
                    self.push(ip, v);
                    self.setseg(CS, s);
                    self.jump(off)
                }
                0x9B => {}
                0x9C => { let f = self.c.fl | 2; self.push(f, v) }
                0x9D => self.c.fl = self.pop(v),
                0x9E => self.c.fl = self.c.fl & !0xFF | self.c.r[0] >> 8 & 0xD5,
                0x9F => { let f = self.c.fl | 2; self.setreg(4, f, 1) }
                0xA0..=0xA3 => {
                    let off = self.fetch(if self.a32 { 4 } else { 2 });
                    let a = self.base[self.over.unwrap_or(DS)].wrapping_add(off);
                    if op < 0xA2 { let x = self.rd(a, n); self.setreg(0, x, n) } else { let x = self.reg(0, n); self.wr(a, x, n) }
                }
                0xA4..=0xA7 | 0xAA..=0xAF => self.string(op & !1, n, rep),
                0xA8 | 0xA9 => { let i = self.fetch(n); self.alu(4, self.reg(0, n), i, n); }
                0xB0..=0xB7 => { let i = self.fetch(1); self.setreg(op as usize & 7, i, 1) }
                0xB8..=0xBF => { let i = self.fetch(v); self.setreg(op as usize & 7, i, v) }
                0xC0 | 0xC1 | 0xD0..=0xD3 => {
                    let (k, l, _) = self.modrm();
                    let count = match op { 0xC0 | 0xC1 => self.fetch(1), 0xD0 | 0xD1 => 1, _ => self.c.r[1] & 255 };
                    let x = self.shift(k, self.get(l, n), count, n);
                    self.set(l, x, n)
                }
                0xC2 | 0xC3 => {
                    let extra = if op == 0xC2 { self.fetch(2) } else { 0 };
                    let t = self.pop(v);
                    self.c.r[4] = self.c.r[4].wrapping_add(extra);
                    self.jump(t)
                }
                0xC4 | 0xC5 => { let (r, l, _) = self.modrm(); self.far(r, l, if op == 0xC4 { ES } else { DS }, v) }
                0xC6 | 0xC7 => { let (_, l, _) = self.modrm(); let i = self.fetch(n); self.set(l, i, n) }
                0xC9 => { self.c.r[4] = self.c.r[5]; let x = self.pop(v); self.setreg(5, x, v) }
                0xCA | 0xCB | 0xCF => {
                    let extra = if op == 0xCA { self.fetch(2) } else { 0 };
                    let (t, s) = (self.pop(v), self.pop(v));
                    if op == 0xCF { self.c.fl = self.pop(v) }
                    self.c.r[4] = self.c.r[4].wrapping_add(extra);
                    self.setseg(CS, s);
                    self.jump(t)
                }
                0xCD => { self.c.arg = self.fetch(1); return TRAP }
                0xD7 => {
                    let a = self.base[self.over.unwrap_or(DS)].wrapping_add(self.c.r[3].wrapping_add(self.c.r[0] & 255) & if self.a32 { !0 } else { 0xFFFF });
                    let x = self.rb(a);
                    self.setreg(0, x, 1)
                }
                0xE0..=0xE3 => {
                    let d = sext(self.fetch(1), 1);
                    let w = if self.a32 { 4 } else { 2 };
                    if op != 0xE3 { let x = self.reg(1, w).wrapping_sub(1); self.setreg(1, x, w) }
                    let (some, z) = (self.reg(1, w) != 0, self.c.fl & ZF != 0);
                    if match op { 0xE0 => some && !z, 0xE1 => some && z, 0xE2 => some, _ => !some } { let t = self.c.ip.wrapping_add(d); self.jump(t) }
                }
                0xE4..=0xE7 | 0xEC..=0xEF => {
                    let p = if op < 0xEC { self.fetch(1) } else { self.c.r[2] & 0xFFFF };
                    if op & 2 == 0 { let x = self.port_in(p, n); self.setreg(0, x, n) } else {
                        for i in 0..n { let x = self.c.r[0] >> (8 * i); self.c.put(self.steps, p + i | 0x8000_0000, x) }
                    }
                }
                0xE8 => { let d = self.fetch(v); let ip = self.c.ip; self.push(ip, v); self.jump(ip.wrapping_add(d)) }
                0xE9 => { let d = self.fetch(v); let t = self.c.ip.wrapping_add(d); self.jump(t) }
                0xEA => { let (off, s) = (self.fetch(v), self.fetch(2)); self.setseg(CS, s); self.jump(off) }
                0xEB => { let d = sext(self.fetch(1), 1); let t = self.c.ip.wrapping_add(d); self.jump(t) }
                0xF5 => self.c.fl ^= CF,
                0xF6 | 0xF7 => {
                    let (k, l, _) = self.modrm();
                    let a = self.get(l, n);
                    match k {
                        0 | 1 => { let i = self.fetch(n); self.alu(4, a, i, n); }
                        2 => self.set(l, !a, n),
                        3 => { let x = self.alu(5, 0, a, n); self.set(l, x, n) }
                        _ => if !self.muldiv(k, a, n) { self.c.ip = start; self.c.arg = 0xF6; return UNKNOWN },
                    }
                }
                0xF8 => self.flag(CF, false),
                0xF9 => self.flag(CF, true),
                0xFA | 0xFB => {}
                0xFC => self.flag(DF, false),
                0xFD => self.flag(DF, true),
                0xFE | 0xFF => {
                    let (k, l, _) = self.modrm();
                    match (k, l) {
                        (0 | 1, _) => {
                            let c = self.c.fl & CF;
                            let x = self.alu(if k == 0 { 0 } else { 5 }, self.get(l, n), 1, n);
                            self.flag(CF, c != 0);
                            self.set(l, x, n)
                        }
                        (2, _) => { let (t, ip) = (self.get(l, v), self.c.ip); self.push(ip, v); self.jump(t) }
                        (4, _) => { let t = self.get(l, v); self.jump(t) }
                        (6, _) => { let x = self.get(l, v); self.push(x, v) }
                        (3 | 5, Loc::Mem(a)) => {
                            let (off, s) = (self.rd(a, v), self.rd(a.wrapping_add(v), 2));
                            if k == 3 { let (cs, ip) = (self.c.seg[CS], self.c.ip); self.push(cs, v); self.push(ip, v) }
                            self.setseg(CS, s);
                            self.jump(off)
                        }
                        _ => { self.c.ip = start; self.c.arg = op; return UNKNOWN }
                    }
                }
                0x0F => {
                    let op = self.fetch(1);
                    let n = if op & 1 == 0 { 1 } else { v };
                    match op {
                        0x80..=0x8F => { let d = self.fetch(v); if self.cond(op & 15) { let t = self.c.ip.wrapping_add(d); self.jump(t) } }
                        0x90..=0x9F => { let (_, l, _) = self.modrm(); let x = self.cond(op & 15) as u32; self.set(l, x, 1) }
                        0xA0 | 0xA8 => { let s = self.c.seg[if op == 0xA0 { 4 } else { 5 }]; self.push(s, v) }
                        0xA1 | 0xA9 => { let s = self.pop(v); self.setseg(if op == 0xA1 { 4 } else { 5 }, s) }
                        0xA3 | 0xAB | 0xB3 | 0xBB | 0xBA => {
                            let (r, mut l, _) = self.modrm();
                            let (k, bit) = if op == 0xBA { (r & 3, self.fetch(1)) } else { (op as usize >> 3 & 3, self.reg(r, v)) };
                            if let (Loc::Mem(a), true) = (l, op != 0xBA) { l = Loc::Mem(a.wrapping_add((sext(bit, v) as i32 >> (3 + v / 2) << (v / 2)) as u32)) }
                            let (a, b) = (self.get(l, v), 1 << (bit & (8 * v - 1)));
                            self.flag(CF, a & b != 0);
                            match k { 1 => self.set(l, a | b, v), 2 => self.set(l, a & !b, v), 3 => self.set(l, a ^ b, v), _ => {} }
                        }
                        0xA4 | 0xA5 | 0xAC | 0xAD => {
                            let (r, l, _) = self.modrm();
                            let count = if op & 1 == 0 { self.fetch(1) } else { self.c.r[1] } & 31;
                            if count != 0 {
                                let (a, b, bits) = (self.get(l, v) as u64, self.reg(r, v) as u64, 8 * v);
                                let (x, c) = if op < 0xA8 { ((a << bits | b) << count >> bits, a >> (bits - count) & 1) } else { ((b << bits | a) >> count, a >> (count - 1) & 1) };
                                self.flag(CF, c != 0);
                                self.szp(x as u32, v);
                                self.set(l, x as u32, v)
                            }
                        }
                        0xAF => { let (r, l, _) = self.modrm(); let b = self.reg(r, v); self.imul(r, l, b, v) }
                        0xB2 | 0xB4 | 0xB5 => { let (r, l, _) = self.modrm(); self.far(r, l, match op { 0xB2 => SS, 0xB4 => 4, _ => 5 }, v) }
                        0xB6 | 0xB7 | 0xBE | 0xBF => {
                            let (r, l, _) = self.modrm();
                            let w = if op & 1 == 0 { 1 } else { 2 };
                            let x = self.get(l, w);
                            self.setreg(r, if op < 0xB8 { x } else { sext(x, w) }, v)
                        }
                        0xBC | 0xBD => {
                            let (r, l, _) = self.modrm();
                            let x = self.get(l, v);
                            self.flag(ZF, x == 0);
                            if x != 0 { self.setreg(r, if op == 0xBC { x.trailing_zeros() } else { 31 - x.leading_zeros() }, v) }
                        }
                        _ => { self.c.ip = start; self.c.arg = 0x0F00 | op | n << 16; return UNKNOWN }
                    }
                }
                _ => { self.c.ip = start; self.c.arg = op; return UNKNOWN }
            }
        }
        LIMIT
    }
    fn far(&mut self, r: usize, l: Loc, s: usize, v: u32) {
        let Loc::Mem(a) = l else { panic!("puntero lejano en registro") };
        let (off, sel) = (self.rd(a, v), self.rd(a.wrapping_add(v), 2));
        self.setseg(s, sel);
        self.setreg(r, off, v)
    }
    fn imul(&mut self, r: usize, l: Loc, b: u32, v: u32) {
        let x = sext(self.get(l, v), v) as i32 as i64 * sext(b, v) as i32 as i64;
        self.flag(CF | OF, x != sext(x as u32, v) as i32 as i64);
        self.setreg(r, x as u32, v)
    }
    fn muldiv(&mut self, k: usize, b: u32, n: u32) -> bool {
        let bits = 8 * n;
        let hi = if n == 1 { 4 } else { 2 }; // ah o dx
        let a = self.reg(0, n);
        if k < 6 {
            let w = if k == 4 { a as u64 * b as u64 } else { (sext(a, n) as i32 as i64 * sext(b, n) as i32 as i64) as u64 };
            self.setreg(0, w as u32, n);
            self.setreg(hi, (w >> bits) as u32, n);
            let big = if k == 4 { w >> bits != 0 } else { w as i64 != sext(w as u32, n) as i32 as i64 };
            self.flag(CF | OF, big);
            return true;
        }
        let w = (self.reg(hi, n) as u64) << bits | a as u64;
        if b == 0 { return false }
        let (q, m) = if k == 6 { (w / b as u64, w % b as u64) } else {
            let (w, b) = ((w << (64 - 2 * bits)) as i64 >> (64 - 2 * bits), sext(b, n) as i32 as i64);
            (w.wrapping_div(b) as u64, w.wrapping_rem(b) as u64)
        };
        let fits = if k == 6 { q <= mask(n) as u64 } else { q as i64 == sext(q as u32, n) as i32 as i64 };
        self.setreg(0, q as u32, n);
        self.setreg(hi, m as u32, n);
        fits
    }
}

#[no_mangle]
pub unsafe extern "C" fn x86_run(c: *mut Cpu, max: u64) -> i32 {
    X86 { c: &mut *c, base: [0; 6], steps: 0, over: None, o32: false, a32: false }.run(max)
}

// ---------------------------------------------------------------- 68000

const XF: u32 = 16;
const NF: u32 = 8;
const ZZ: u32 = 4;
const VF: u32 = 2;
const KF: u32 = 1;

struct M68<'a> {
    c: &'a mut Cpu,
    steps: u64,
}

#[derive(Clone, Copy)]
enum Ea {
    R(usize),
    M(u32),
    I(u32),
}

impl M68<'_> {
    fn rd(&self, a: u32, n: u32) -> u32 {
        let a = a & 0xFF_FFFF;
        assert!(a + n <= self.c.size, "68000: lectura en {a:#x}, pc {:#x}", self.c.ip);
        (0..n).fold(0, |v, i| v << 8 | unsafe { *self.c.mem.add((a + i) as usize) } as u32)
    }
    fn wr(&mut self, a: u32, v: u32, n: u32) {
        let a = a & 0xFF_FFFF;
        assert!(a + n <= self.c.size, "68000: escritura en {a:#x}, pc {:#x}", self.c.ip);
        for i in 0..n {
            let b = v >> (8 * (n - 1 - i));
            if a + i >= self.c.lo && a + i < self.c.hi { self.c.put(self.steps, a + i, b) } else { unsafe { *self.c.mem.add((a + i) as usize) = b as u8 } }
        }
    }
    fn next(&mut self, n: u32) -> u32 {
        let v = self.rd(self.c.ip, n);
        self.c.ip += n;
        v
    }
    fn imm(&mut self, n: u32) -> u32 {
        if n == 1 { self.next(2) & 255 } else { self.next(n) }
    }
    fn index(&mut self, base: u32) -> u32 {
        let w = self.next(2);
        let x = self.c.r[w as usize >> 12];
        base.wrapping_add(if w & 0x800 != 0 { x } else { sext(x, 2) }).wrapping_add(sext(w, 1))
    }
    fn ea(&mut self, m: u32, n: u32) -> Ea {
        let (mode, r) = (m >> 3 & 7, m as usize & 7);
        let step = if n == 1 && r == 7 { 2 } else { n };
        match mode {
            0 => Ea::R(r),
            1 => Ea::R(r + 8),
            2 => Ea::M(self.c.r[r + 8]),
            3 => { let a = self.c.r[r + 8]; self.c.r[r + 8] = a.wrapping_add(step); Ea::M(a) }
            4 => { let a = self.c.r[r + 8].wrapping_sub(step); self.c.r[r + 8] = a; Ea::M(a) }
            5 => { let d = sext(self.next(2), 2); Ea::M(self.c.r[r + 8].wrapping_add(d)) }
            6 => { let b = self.c.r[r + 8]; Ea::M(self.index(b)) }
            _ => match r {
                0 => Ea::M(sext(self.next(2), 2)),
                1 => Ea::M(self.next(4)),
                2 => { let p = self.c.ip; Ea::M(p.wrapping_add(sext(self.next(2), 2))) }
                3 => { let p = self.c.ip; Ea::M(self.index(p)) }
                _ => Ea::I(self.imm(n)),
            },
        }
    }
    fn get(&self, e: Ea, n: u32) -> u32 {
        match e { Ea::R(i) => self.c.r[i] & mask(n), Ea::M(a) => self.rd(a, n), Ea::I(v) => v }
    }
    fn set(&mut self, e: Ea, v: u32, n: u32) {
        match e {
            Ea::R(i) if i > 7 => self.c.r[i] = sext(v, n),
            Ea::R(i) => self.c.r[i] = self.c.r[i] & !mask(n) | v & mask(n),
            Ea::M(a) => self.wr(a, v, n),
            Ea::I(_) => panic!("68000: escritura en inmediato"),
        }
    }
    fn addr(&mut self, m: u32) -> u32 {
        match self.ea(m, 4) { Ea::M(a) => a, _ => panic!("68000: hace falta una dirección, pc {:#x}", self.c.ip) }
    }
    fn flag(&mut self, f: u32, on: bool) {
        if on { self.c.fl |= f } else { self.c.fl &= !f }
    }
    fn nz(&mut self, v: u32, n: u32) {
        self.flag(ZZ, v & mask(n) == 0);
        self.flag(NF, v & top(n) != 0);
        self.flag(VF | KF, false)
    }
    /// a + b (o a - b); `x` arrastra X y conserva Z, como ADDX y SUBX.
    fn sum(&mut self, a: u32, b: u32, n: u32, minus: bool, x: bool) -> u32 {
        let (m, c) = (mask(n), (x && self.c.fl & XF != 0) as u64);
        let (r, carry) = if minus { ((a as u64).wrapping_sub(b as u64 + c), b as u64 + c > a as u64) } else { (a as u64 + b as u64 + c, a as u64 + b as u64 + c > m as u64) };
        let (r, was) = (r as u32 & m, self.c.fl & ZZ != 0);
        self.nz(r, n);
        if x && r == 0 { self.flag(ZZ, was) }
        self.flag(VF, (if minus { a ^ b } else { !(a ^ b) }) & (a ^ r) & top(n) != 0);
        self.flag(KF, carry);
        r
    }
    fn cond(&self, k: u32) -> bool {
        let f = |b| self.c.fl & b != 0;
        let v = match k >> 1 {
            0 => true,
            1 => !f(KF) && !f(ZZ),
            2 => !f(KF),
            3 => !f(ZZ),
            4 => !f(VF),
            5 => !f(NF),
            6 => f(NF) == f(VF),
            _ => !f(ZZ) && f(NF) == f(VF),
        };
        v != (k & 1 != 0)
    }
    fn push(&mut self, v: u32) {
        self.c.r[15] = self.c.r[15].wrapping_sub(4);
        self.wr(self.c.r[15], v, 4)
    }
    fn pop(&mut self, n: u32) -> u32 {
        let v = self.rd(self.c.r[15], n);
        self.c.r[15] = self.c.r[15].wrapping_add(n);
        v
    }
    fn shift(&mut self, kind: u32, left: bool, mut v: u32, count: u32, n: u32) -> u32 {
        let (t, m, bits) = (top(n), mask(n), 8 * n);
        let (mut carry, mut over) = (kind == 2 && self.c.fl & XF != 0, false);
        for _ in 0..count {
            let out = v & (if left { t } else { 1 }) != 0;
            let x = self.c.fl & XF != 0;
            let r = match (kind, left) {
                (0 | 1, true) => v << 1,
                (0, false) => v >> 1 | v & t,
                (1, false) => v >> 1,
                (2, true) => v << 1 | x as u32,
                (2, false) => v >> 1 | if x { t } else { 0 },
                (_, true) => v << 1 | v >> (bits - 1),
                (_, false) => v >> 1 | v << (bits - 1),
            } & m;
            over |= (r ^ v) & t != 0;
            if kind != 3 { self.flag(XF, out) }
            carry = out;
            v = r;
        }
        self.nz(v, n);
        self.flag(KF, carry);
        self.flag(VF, kind == 0 && left && over);
        v
    }

    fn run(&mut self, max: u64) -> i32 {
        while self.steps < max {
            if self.c.ip == self.c.stop { return DONE }
            let start = self.c.ip;
            self.steps += 1;
            let w = self.next(2);
            let (hi, m, dn) = (w >> 12, w & 63, w as usize >> 9 & 7);
            let s = w >> 6 & 3;
            let n = 1 << s; // 1, 2, 4 (8 = no es un tamaño)
            let ok = match hi {
                0 if w & 0x138 == 0x108 => {
                    // MOVEP
                    let a = self.c.r[8 + (w as usize & 7)].wrapping_add(sext(self.next(2), 2));
                    let k = if w & 64 != 0 { 4 } else { 2 };
                    for i in 0..k {
                        let sh = 8 * (k - 1 - i);
                        if w & 128 != 0 { let v = self.c.r[dn] >> sh; self.wr(a + 2 * i, v & 255, 1) } else {
                            let v = self.rd(a + 2 * i, 1);
                            self.c.r[dn] = self.c.r[dn] & !(255 << sh) | v << sh
                        }
                    }
                    true
                }
                0 if w & 0x100 != 0 || dn == 4 => {
                    let bit = if w & 0x100 != 0 { self.c.r[dn] } else { self.next(2) };
                    let k = if m < 8 { 4 } else { 1 };
                    let e = self.ea(m, k);
                    let (v, b) = (self.get(e, k), 1 << (bit & (8 * k - 1)));
                    self.flag(ZZ, v & b == 0);
                    match s { 1 => self.set(e, v ^ b, k), 2 => self.set(e, v & !b, k), 3 => self.set(e, v | b, k), _ => {} }
                    true
                }
                0 if n < 8 && dn != 7 => {
                    let b = self.imm(n);
                    if m == 0x3C {
                        // a CCR o SR
                        let keep = if n == 1 { 0xFF00 } else { 0 };
                        let f = self.c.fl;
                        self.c.fl = match dn { 0 => f | b, 1 => f & (b | keep), _ => f ^ b };
                    } else {
                        let e = self.ea(m, n);
                        let a = self.get(e, n);
                        match dn {
                            2 | 3 => { let r = self.sum(a, b, n, dn == 2, false); let c = self.c.fl & KF != 0; self.flag(XF, c); self.set(e, r, n) }
                            6 => { self.sum(a, b, n, true, false); }
                            _ => { let r = match dn { 0 => a | b, 1 => a & b, _ => a ^ b }; self.nz(r, n); self.set(e, r, n) }
                        }
                    }
                    true
                }
                1..=3 => {
                    let n = [0, 1, 4, 2][hi as usize];
                    let e = self.ea(m, n);
                    let v = self.get(e, n);
                    let to = self.ea(w >> 3 & 0x38 | dn as u32, n);
                    if w >> 6 & 7 != 1 { self.nz(v, n) }
                    self.set(to, v, n);
                    true
                }
                4 => self.four(w, m, dn, s, n),
                5 if s == 3 => {
                    let c = self.cond(w >> 8 & 15);
                    if m >> 3 == 1 {
                        let (p, d, r) = (self.c.ip, sext(self.next(2), 2), w as usize & 7);
                        if !c {
                            let v = self.c.r[r].wrapping_sub(1) & 0xFFFF;
                            self.c.r[r] = self.c.r[r] & 0xFFFF_0000 | v;
                            if v != 0xFFFF { self.c.ip = p.wrapping_add(d) }
                        }
                    } else { let e = self.ea(m, 1); self.set(e, if c { 255 } else { 0 }, 1) }
                    true
                }
                5 => {
                    let (b, minus) = (if dn == 0 { 8 } else { dn as u32 }, w & 0x100 != 0);
                    let e = self.ea(m, n);
                    if let Ea::R(i @ 8..) = e { self.c.r[i] = if minus { self.c.r[i].wrapping_sub(b) } else { self.c.r[i].wrapping_add(b) } } else {
                        let r = self.sum(self.get(e, n), b, n, minus, false);
                        let c = self.c.fl & KF != 0;
                        self.flag(XF, c);
                        self.set(e, r, n)
                    }
                    true
                }
                6 => {
                    let p = self.c.ip;
                    let d = if w & 255 == 0 { sext(self.next(2), 2) } else { sext(w, 1) };
                    if w >> 8 & 15 == 1 { let ip = self.c.ip; self.push(ip); self.c.ip = p.wrapping_add(d) } else if self.cond(w >> 8 & 15) { self.c.ip = p.wrapping_add(d) }
                    true
                }
                7 => { let v = sext(w, 1); self.c.r[dn] = v; self.nz(v, 4); true }
                8 | 12 if s == 3 => {
                    let e = self.ea(m, 2);
                    let b = self.get(e, 2);
                    let (a, signed) = (self.c.r[dn], w & 0x100 != 0);
                    if hi == 12 {
                        self.c.r[dn] = if signed { sext(a, 2).wrapping_mul(sext(b, 2)) } else { (a & 0xFFFF) * b };
                        let v = self.c.r[dn];
                        self.nz(v, 4);
                        true
                    } else if b == 0 { false } else {
                        let (q, r, fits) = if signed {
                            let (a, b) = (a as i32 as i64, sext(b, 2) as i32 as i64);
                            ((a / b) as u32, (a % b) as u32, (-32768..32768).contains(&(a / b)))
                        } else { (a / b, a % b, a / b < 65536) };
                        if fits { self.c.r[dn] = r << 16 | q & 0xFFFF; self.nz(q, 2) } else { self.flag(VF, true) }
                        true
                    }
                }
                8 | 12 if w & 0x1F0 == 0x100 => false, // SBCD y ABCD
                12 if w & 0x130 == 0x100 => {
                    let (x, y) = (dn + if w >> 3 & 31 == 9 { 8 } else { 0 }, (w as usize & 7) + if w >> 3 & 31 == 8 { 0 } else { 8 });
                    self.c.r.swap(x, y);
                    true
                }
                8 | 12 => {
                    let e = self.ea(m, n);
                    let (a, b) = (self.get(e, n), self.c.r[dn] & mask(n));
                    let r = if hi == 8 { a | b } else { a & b };
                    self.nz(r, n);
                    self.set(if w & 0x100 != 0 { e } else { Ea::R(dn) }, r, n);
                    true
                }
                9 | 13 | 11 if s == 3 => {
                    let k = if w & 0x100 != 0 { 4 } else { 2 };
                    let e = self.ea(m, k);
                    let (a, b) = (self.c.r[dn + 8], sext(self.get(e, k), k));
                    match hi { 9 => self.c.r[dn + 8] = a.wrapping_sub(b), 13 => self.c.r[dn + 8] = a.wrapping_add(b), _ => { self.sum(a, b, 4, true, false); } }
                    true
                }
                9 | 13 if w & 0x130 == 0x100 => {
                    let (to, from) = if w & 8 != 0 { let f = self.ea(0x20 | w & 7, n); (self.ea(0x20 | dn as u32, n), f) } else { (Ea::R(dn), Ea::R(w as usize & 7)) };
                    let r = self.sum(self.get(to, n), self.get(from, n), n, hi == 9, true);
                    let c = self.c.fl & KF != 0;
                    self.flag(XF, c);
                    self.set(to, r, n);
                    true
                }
                9 | 13 => {
                    let e = self.ea(m, n);
                    let (v, d) = (self.get(e, n), self.c.r[dn] & mask(n));
                    let (to, a, b) = if w & 0x100 != 0 { (e, v, d) } else { (Ea::R(dn), d, v) };
                    let r = self.sum(a, b, n, hi == 9, false);
                    let c = self.c.fl & KF != 0;
                    self.flag(XF, c);
                    self.set(to, r, n);
                    true
                }
                11 => {
                    if w & 0x138 == 0x108 {
                        let b = self.ea(0x18 | w & 7, n);
                        let a = self.ea(0x18 | dn as u32, n);
                        self.sum(self.get(a, n), self.get(b, n), n, true, false);
                    } else {
                        let e = self.ea(m, n);
                        let (v, d) = (self.get(e, n), self.c.r[dn] & mask(n));
                        if w & 0x100 != 0 { self.nz(v ^ d, n); self.set(e, v ^ d, n) } else { self.sum(d, v, n, true, false); }
                    }
                    true
                }
                14 => {
                    let left = w & 0x100 != 0;
                    if s == 3 {
                        let e = self.ea(m, 2);
                        let r = self.shift(w >> 9 & 3, left, self.get(e, 2), 1, 2);
                        self.set(e, r, 2)
                    } else {
                        let count = if w & 32 != 0 { self.c.r[dn] & 63 } else if dn == 0 { 8 } else { dn as u32 };
                        let e = Ea::R(w as usize & 7);
                        let r = self.shift(w >> 3 & 3, left, self.get(e, n), count, n);
                        self.set(e, r, n)
                    }
                    true
                }
                15 => { self.c.arg = w; return TRAP }
                _ => false,
            };
            if !ok {
                (self.c.ip, self.c.arg) = (start, w);
                return if w & 0xFFF0 == 0x4E40 { self.c.ip += 2; TRAP } else { UNKNOWN };
            }
        }
        LIMIT
    }
    fn four(&mut self, w: u32, m: u32, dn: usize, s: u32, n: u32) -> bool {
        match w {
            0x4E71 => {}
            0x4E75 => self.c.ip = self.pop(4),
            0x4E73 => { self.c.fl = self.pop(2); self.c.ip = self.pop(4) }
            0x4E50..=0x4E57 => {
                let r = 8 + (w as usize & 7);
                let (v, d) = (self.c.r[r], sext(self.next(2), 2));
                self.push(v);
                self.c.r[r] = self.c.r[15];
                self.c.r[15] = self.c.r[15].wrapping_add(d)
            }
            0x4E58..=0x4E5F => { let r = 8 + (w as usize & 7); self.c.r[15] = self.c.r[r]; self.c.r[r] = self.pop(4) }
            _ if w & 0xF1C0 == 0x41C0 => self.c.r[dn + 8] = self.addr(m),
            _ if w & 0xFFC0 == 0x4E80 => { let a = self.addr(m); let ip = self.c.ip; self.push(ip); self.c.ip = a }
            _ if w & 0xFFC0 == 0x4EC0 => self.c.ip = self.addr(m),
            _ if w & 0xFFF8 == 0x4840 => { let r = w as usize & 7; self.c.r[r] = self.c.r[r].rotate_left(16); let v = self.c.r[r]; self.nz(v, 4) }
            _ if w & 0xFFC0 == 0x4840 => { let a = self.addr(m); self.push(a) }
            _ if w & 0xFFB8 == 0x4880 => {
                let (r, k) = (w as usize & 7, if w & 64 != 0 { 4 } else { 2 });
                let v = sext(self.c.r[r], k / 2);
                self.nz(v, k);
                self.set(Ea::R(r), v, k)
            }
            _ if w & 0xFB80 == 0x4880 => {
                // MOVEM
                let (list, k) = (self.next(2), if w & 64 != 0 { 4 } else { 2 });
                if m >> 3 == 4 {
                    let r = 8 + (m as usize & 7);
                    for i in (0..16).filter(|i| list >> i & 1 != 0) { let v = self.c.r[15 - i]; self.c.r[r] = self.c.r[r].wrapping_sub(k); self.wr(self.c.r[r], v, k) }
                } else {
                    let mut a = if m >> 3 == 3 { self.c.r[8 + (m as usize & 7)] } else { self.addr(m) };
                    for i in (0..16).filter(|i| list >> i & 1 != 0) {
                        if w & 0x400 != 0 { self.c.r[i] = sext(self.rd(a, k), k) } else { let v = self.c.r[i]; self.wr(a, v, k) }
                        a = a.wrapping_add(k)
                    }
                    if m >> 3 == 3 { self.c.r[8 + (m as usize & 7)] = a }
                }
            }
            _ if w & 0xFFC0 == 0x40C0 => { let e = self.ea(m, 2); let f = self.c.fl; self.set(e, f, 2) }
            _ if w & 0xFFC0 == 0x44C0 => { let e = self.ea(m, 2); self.c.fl = self.c.fl & 0xFF00 | self.get(e, 2) & 31 }
            _ if w & 0xFFC0 == 0x46C0 => { let e = self.ea(m, 2); self.c.fl = self.get(e, 2) }
            _ if w & 0xFFC0 == 0x4AC0 => { let e = self.ea(m, 1); let v = self.get(e, 1); self.nz(v, 1); self.set(e, v | 128, 1) }
            _ if s < 3 && matches!(w >> 8, 0x40 | 0x42 | 0x44 | 0x46 | 0x4A) => {
                let e = self.ea(m, n);
                let v = self.get(e, n);
                match w >> 8 {
                    0x42 => { self.nz(0, n); self.set(e, 0, n) }
                    0x46 => { let r = !v & mask(n); self.nz(r, n); self.set(e, r, n) }
                    0x4A => self.nz(v, n),
                    k => { let r = self.sum(0, v, n, true, k == 0x40); let c = self.c.fl & KF != 0; self.flag(XF, c); self.set(e, r, n) }
                }
            }
            _ => return false,
        }
        true
    }
}

#[no_mangle]
pub unsafe extern "C" fn m68_run(c: *mut Cpu, max: u64) -> i32 {
    M68 { c: &mut *c, steps: 0 }.run(max)
}

// ---------------------------------------------------------------- chips

/// Recorre `count` muestras a `rate` Hz; antes de cada una aplica los (microsegundo, registro, valor) que ya tocan.
unsafe fn play<C>(chip: &mut C, log: *const [u32; 3], n: u32, count: u32, rate: f64, write: fn(&mut C, u32, u32), mut sample: impl FnMut(&mut C, usize)) {
    let mut i = 0;
    for k in 0..count as usize {
        while i < n as usize && (*log.add(i))[0] as f64 * rate <= k as f64 * 1e6 {
            let [_, r, v] = *log.add(i);
            write(chip, r, v);
            i += 1
        }
        sample(chip, k)
    }
}

struct Tables {
    sin: [u16; 256],
    exp: [u16; 256],
}
impl Tables {
    fn new() -> Self {
        let f = |i: usize| (i as f64 * 2.0 + 1.0) * std::f64::consts::PI / 1024.0;
        Tables {
            sin: std::array::from_fn(|i| (-f(i).sin().log2() * 256.0).round() as u16),
            exp: std::array::from_fn(|i| ((2f64.powf((255 - i) as f64 / 256.0)) * 1024.0).round() as u16),
        }
    }
    /// Atenuación total en pasos de 1/256 de octava -> amplitud de 13 bits.
    fn volume(&self, a: u32) -> i32 {
        ((self.exp[a as usize & 255] as u32) << 2 >> (a >> 8).min(31)) as i32
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Phase { Attack, Decay, Sustain, Release }

#[derive(Clone, Copy)]
struct Slot { phase: u32, env: i32, state: Phase, on: bool, out: [i32; 2] }
const QUIET: Slot = Slot { phase: 0, env: 0x3FF, state: Phase::Release, on: false, out: [0; 2] };

/// Incrementos de la envolvente por ritmo (0-63) y paso (0-7), comunes a las familias OPL, OPN y OPM.
fn increment(rate: u32, step: u32) -> i32 {
    const SLOW: [u32; 4] = [0x1010_1010, 0x1011_1010, 0x1110_1110, 0x1111_1110];
    const FAST: [u32; 4] = [0x1111_1111, 0x2111_2111, 0x2121_2121, 0x2221_2221];
    let (row, k) = (rate >> 2, rate as usize & 3);
    let t = match rate {
        0 | 1 => 0,
        2..=5 => 0x1010_1010,
        6 | 7 => 0x1110_1110,
        8..=47 => SLOW[k],
        48..=59 => FAST[k] << (row - 12),
        _ => 0x8888_8888,
    };
    (t >> (4 * step) & 15) as i32
}
impl Slot {
    fn key(&mut self, on: bool, attack: u32) {
        if on && !self.on {
            (self.phase, self.state) = (0, Phase::Attack);
            if attack >= 62 { self.env = 0 }
        } else if !on && self.on { self.state = Phase::Release }
        self.on = on
    }
    fn envelope(&mut self, clock: u32, rate: u32, sustain: i32) {
        if self.state == Phase::Attack && self.env == 0 { self.state = Phase::Decay }
        if self.state == Phase::Decay && self.env >= sustain { self.state = Phase::Sustain }
        let shift = rate >> 2;
        let c = (clock as u64) << shift;
        if c & 0x7FF != 0 { return }
        let inc = increment(rate, (c >> shift.max(11)) as u32 & 7);
        if self.state == Phase::Attack { if rate < 62 { self.env += (!self.env * inc) >> 4 } } else { self.env = (self.env + inc).min(0x3FF) }
    }
    fn push(&mut self, v: i32) -> i32 { self.out = [v, self.out[0]]; v }
}

/// YM3812 (OPL2), sin modo de ritmo. Mono, a reloj/72.
struct Opl { r: [u8; 256], s: [Slot; 18], t: Tables, n: u32 }
impl Opl {
    fn offset(i: usize) -> usize { i / 6 * 8 + i % 6 }
    fn channel(&self, i: usize) -> (usize, u32, u32) {
        let c = i / 6 * 3 + i % 3;
        (c, self.r[0xA0 + c] as u32 | (self.r[0xB0 + c] as u32 & 3) << 8, self.r[0xB0 + c] as u32 >> 2 & 7)
    }
    fn rate(&self, i: usize, r: u8) -> u32 {
        let (_, f, block) = self.channel(i);
        let key = block * 2 + (if self.r[8] & 64 != 0 { f >> 8 } else { f >> 9 } & 1);
        if r == 0 { 0 } else { (r as u32 * 4 + if self.r[0x20 + Self::offset(i)] & 16 != 0 { key } else { key >> 2 }).min(63) }
    }
    fn write(&mut self, reg: u32, v: u32) {
        assert!(reg != 0xBD || v & 32 == 0, "OPL2: modo de ritmo");
        self.r[reg as usize] = v as u8;
        if let c @ 0xB0..=0xB8 = reg as usize {
            for op in 0..2 {
                let i = (c - 0xB0) / 3 * 6 + (c - 0xB0) % 3 + 3 * op;
                let attack = self.rate(i, self.r[0x60 + Self::offset(i)] >> 4);
                self.s[i].key(v & 32 != 0, attack)
            }
        }
    }
    fn slot(&mut self, i: usize, modulation: i32) -> i32 {
        const MUL: [u32; 16] = [1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30];
        const KSL: [i32; 16] = [0, 24, 32, 37, 40, 43, 45, 47, 48, 50, 51, 52, 53, 54, 55, 56];
        let (o, (_, mut f, block)) = (Self::offset(i), self.channel(i));
        let (flags, level, wave) = (self.r[0x20 + o], self.r[0x40 + o], if self.r[1] & 32 != 0 { self.r[0xE0 + o] & 3 } else { 0 });
        let (ad, sr) = (self.r[0x60 + o], self.r[0x80 + o]);
        let rate = match self.s[i].state {
            Phase::Attack => ad >> 4,
            Phase::Decay => ad & 15,
            Phase::Sustain if flags & 32 != 0 => 0,
            _ => sr & 15,
        };
        let (rate, sl) = (self.rate(i, rate), (sr >> 4) as i32);
        self.s[i].envelope(self.n, rate, if sl == 15 { 31 } else { sl } << 5);
        let mut att = self.s[i].env + ((level as i32 & 63) << 3);
        let ksl = [0, 2, 1, 3][level as usize >> 6];
        if ksl != 0 { att += (KSL[f as usize >> 6] - 8 * (block as i32 ^ 7)).max(0) << ksl }
        if flags & 128 != 0 {
            let k = self.n % (210 * 64);
            att += (k.min(210 * 64 - 1 - k) >> (if self.r[0xBD] & 128 != 0 { 7 } else { 9 })) as i32
        }
        if flags & 64 != 0 {
            let d = [8, 4, 0, -4, -8, -4, 0, 4][self.n as usize >> 10 & 7] >> (if self.r[0xBD] & 64 != 0 { 0 } else { 1 });
            f = f.wrapping_add((((f >> 7) as i32 * d) >> 3) as u32)
        }
        let p = (self.s[i].phase >> 10).wrapping_add(modulation as u32) & 1023;
        self.s[i].phase = self.s[i].phase.wrapping_add((f << block) * MUL[flags as usize & 15] / 2);
        let v = if att >= 0x3FF || wave == 1 && p & 512 != 0 || wave == 3 && p & 256 != 0 { 0 } else {
            let q = if p & 256 != 0 { 255 - (p & 255) } else { p & 255 };
            self.t.volume(self.t.sin[q as usize] as u32 + ((att as u32) << 2))
        };
        self.s[i].push(if wave == 0 && p & 512 != 0 { -v } else { v })
    }
    fn sample(&mut self) -> i32 {
        self.n += 1;
        (0..9).map(|c| {
            let (a, k) = (c / 3 * 6 + c % 3, self.r[0xC0 + c]);
            let fb = k >> 1 & 7;
            let own = if fb == 0 { 0 } else { (self.s[a].out[0] + self.s[a].out[1]) >> (10 - fb) };
            let x = self.slot(a, own);
            if k & 1 != 0 { x + self.slot(a + 3, 0) } else { self.slot(a + 3, x >> 1) }
        }).sum()
    }
}

#[no_mangle]
pub unsafe extern "C" fn opl2(log: *const [u32; 3], n: u32, out: *mut f32, count: u32, rate: f64) {
    let mut chip = Opl { r: [0; 256], s: [QUIET; 18], t: Tables::new(), n: 0 };
    play(&mut chip, log, n, count, rate, Opl::write, |c, k| *out.add(k) = c.sample() as f32 / 8192.0)
}

/// YM2151 (OPM). Estéreo, a reloj/64. El tono sale de una fórmula y no de la tabla del chip (menos de un cent de diferencia).
struct Opm { r: [u8; 256], s: [Slot; 32], t: Tables, n: u32, lfo: u32, noise: u32, noise_at: f64, freq: [f64; 32] }
impl Opm {
    fn rate(&self, i: usize, r: u32) -> u32 {
        let key = self.r[0x28 + i % 8] as u32 >> 2 & 31;
        if r == 0 { 0 } else { (r * 2 + (key >> (3 - (self.r[0x80 + i] >> 6)))).min(63) }
    }
    /// Paso de fase del operador, con `bend` 1/64 de semitono por el LFO.
    fn step(&self, i: usize, bend: f64) -> f64 {
        const DT1: [[u8; 32]; 3] = [
            [0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 8, 8],
            [1, 1, 1, 1, 2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 16, 16, 16],
            [2, 2, 2, 2, 2, 3, 3, 3, 4, 4, 4, 5, 5, 6, 6, 7, 8, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 20, 22, 22, 22, 22],
        ];
        let (kc, kf) = (self.r[0x28 + i % 8] as u32 & 127, self.r[0x30 + i % 8] >> 2);
        let note = (kc >> 4) * 12 + (kc & 15) - (kc & 15) / 4; // 0 = do sostenido; 0x4A = la 440 a 3,579545 MHz
        let d2 = [0.0, 384.0, 500.0, 608.0][self.r[0xC0 + i] as usize >> 6];
        let semis = note as f64 - 56.0 + (kf as f64 + d2 + bend) / 64.0;
        let mut p = (440.0 * 2f64.powf(semis / 12.0) * 1048576.0 / (3579545.0 / 64.0)).round();
        let dm = self.r[0x40 + i] as usize;
        if dm >> 4 & 3 != 0 { let d = DT1[(dm >> 4 & 3) - 1][kc as usize >> 2] as f64; p += if dm & 64 != 0 { -d } else { d } }
        p * if dm & 15 == 0 { 0.5 } else { (dm & 15) as f64 }
    }
    fn write(&mut self, reg: u32, v: u32) {
        let reg = reg as usize;
        if reg == 0x19 { self.r[if v & 128 != 0 { 0x1A } else { 0x19 }] = v as u8 & 127; return }
        self.r[reg] = v as u8;
        if reg == 8 {
            for (k, bit) in [3, 5, 4, 6].iter().enumerate() {
                let i = k * 8 + (v as usize & 7);
                let attack = self.rate(i, self.r[0x80 + i] as u32 & 31);
                self.s[i].key(v >> bit & 1 != 0, attack)
            }
        }
        for i in 0..32 { if matches!(reg, 0x28..=0x37) && i % 8 == reg & 7 || reg == 0x40 + i || reg == 0xC0 + i { self.freq[i] = self.step(i, 0.0) } }
    }
    fn slot(&mut self, i: usize, modulation: i32, am: i32, bend: f64) -> i32 {
        let (ka, am_d1, d2, slrr) = (self.r[0x80 + i], self.r[0xA0 + i], self.r[0xC0 + i], self.r[0xE0 + i]);
        if self.n % 3 == 0 {
            let r = match self.s[i].state { Phase::Attack => ka & 31, Phase::Decay => am_d1 & 31, Phase::Sustain => d2 & 31, Phase::Release => (slrr & 15) * 2 + 1 };
            let (rate, sl) = (self.rate(i, r as u32), (slrr >> 4) as i32);
            self.s[i].envelope(self.n / 3, rate, if sl == 15 { 31 } else { sl } << 5)
        }
        let att = self.s[i].env + ((self.r[0x60 + i] as i32 & 127) << 3) + if am_d1 & 128 != 0 { am } else { 0 };
        let p = (self.s[i].phase >> 10).wrapping_add(modulation as u32) & 1023;
        let step = if bend != 0.0 { self.step(i, bend) } else { self.freq[i] };
        self.s[i].phase = self.s[i].phase.wrapping_add(step as u32) & 0xF_FFFF;
        if i == 31 && self.r[15] & 128 != 0 {
            let v = (0x3FF - att.min(0x3FF)) * 2;
            return self.s[i].push(if self.noise & 1 != 0 { -v } else { v });
        }
        let q = if p & 256 != 0 { 255 - (p & 255) } else { p & 255 };
        let v = if att >= 0x3FF { 0 } else { self.t.volume(self.t.sin[q as usize] as u32 + ((att as u32) << 2)) };
        self.s[i].push(if p & 512 != 0 { -v } else { v })
    }
    fn sample(&mut self) -> (i32, i32) {
        self.n = self.n.wrapping_add(1);
        self.noise_at += 1.0 / (32 - (self.r[15] as u32 & 31)).max(1) as f64 / 0.5;
        while self.noise_at >= 1.0 { self.noise_at -= 1.0; let b = self.noise ^ self.noise >> 3; self.noise = self.noise >> 1 | (b & 1) << 16 }
        if self.r[1] & 2 != 0 { self.lfo = 0 } else { let f = self.r[0x18] as u32; self.lfo = self.lfo.wrapping_add((16 + (f & 15)) << (f >> 4)) }
        let x = self.lfo >> 22 & 255;
        let (am, pm) = match self.r[0x1B] & 3 {
            0 => (255 - x as i32, if x < 128 { x as i32 } else { x as i32 - 255 }),
            1 => if x < 128 { (255, 127) } else { (0, -127) },
            2 => { let t = if x < 128 { 255 - 2 * x as i32 } else { 2 * x as i32 - 256 }; (t, [x as i32 * 2, 255 - 2 * x as i32, 2 * x as i32 - 511][match x { 0..=63 => 0, 64..=191 => 1, _ => 2 }]) }
            _ => ((self.noise & 255) as i32, (self.noise & 255) as i32 - 128),
        };
        let (am, pm) = (am * self.r[0x19] as i32 >> 7, pm as f64 * self.r[0x1A] as f64 / 128.0 / 127.0);
        let (mut left, mut right) = (0, 0);
        for c in 0..8 {
            let (ctl, sens) = (self.r[0x20 + c], self.r[0x38 + c]);
            let am = if sens & 3 == 0 { 0 } else { am << ((sens & 3) - 1) };
            let bend = pm * [0.0, 5.0, 10.0, 20.0, 50.0, 100.0, 400.0, 700.0][sens as usize >> 4 & 7] * 0.64;
            let fb = ctl >> 3 & 7;
            let own = if fb == 0 { 0 } else { (self.s[c].out[0] + self.s[c].out[1]) >> (10 - fb) };
            let (m1, c1, m2, c2) = (c, c + 16, c + 8, c + 24);
            let a = self.slot(m1, own, am, bend);
            let half = |v: i32| v >> 1;
            let v = match ctl & 7 {
                0 => { let b = self.slot(c1, half(a), am, bend); let d = self.slot(m2, half(b), am, bend); self.slot(c2, half(d), am, bend) }
                1 => { let b = self.slot(c1, 0, am, bend); let d = self.slot(m2, half(a + b), am, bend); self.slot(c2, half(d), am, bend) }
                2 => { let b = self.slot(c1, 0, am, bend); let d = self.slot(m2, half(b), am, bend); self.slot(c2, half(a + d), am, bend) }
                3 => { let b = self.slot(c1, half(a), am, bend); let d = self.slot(m2, 0, am, bend); self.slot(c2, half(b + d), am, bend) }
                4 => { let b = self.slot(c1, half(a), am, bend); let d = self.slot(m2, 0, am, bend); b + self.slot(c2, half(d), am, bend) }
                5 => { let m = half(a); self.slot(c1, m, am, bend) + self.slot(m2, m, am, bend) + self.slot(c2, m, am, bend) }
                6 => self.slot(c1, half(a), am, bend) + self.slot(m2, 0, am, bend) + self.slot(c2, 0, am, bend),
                _ => a + self.slot(c1, 0, am, bend) + self.slot(m2, 0, am, bend) + self.slot(c2, 0, am, bend),
            };
            if ctl & 64 != 0 { left += v }
            if ctl & 128 != 0 { right += v }
        }
        (left, right)
    }
}

#[no_mangle]
pub unsafe extern "C" fn opm(log: *const [u32; 3], n: u32, out: *mut f32, count: u32, rate: f64) {
    let mut chip = Opm { r: [0; 256], s: [QUIET; 32], t: Tables::new(), n: 0, lfo: 0, noise: 1, noise_at: 0.0, freq: [0.0; 32] };
    play(&mut chip, log, n, count, rate, Opm::write, |c, k| {
        let (l, r) = c.sample();
        (*out.add(2 * k), *out.add(2 * k + 1)) = (l as f32 / 8192.0, r as f32 / 8192.0)
    })
}

/// YM2149 (Atari ST) a 2 MHz: promedia los 250000/s pasos del chip dentro de cada muestra. Mono.
struct Psg { r: [u8; 16], tone: [(u32, bool); 3], noise: (u32, u32), env: (u32, u32), hold: bool, half: bool }
impl Psg {
    fn write(&mut self, reg: u32, v: u32) {
        self.r[reg as usize & 15] = v as u8;
        if reg == 13 { self.env = (0, 0); self.hold = false }
    }
    fn period(&self, i: usize, bits: u32) -> u32 {
        ((self.r[i] as u32 | (self.r[i + 1] as u32) << 8) & ((1 << bits) - 1)).max(1)
    }
    fn step(&mut self) -> f32 {
        // envolvente: 32 niveles, un paso cada `periodo` vueltas; ruido y tonos: la mitad de ritmo que ella
        let p = self.period(11, 16);
        self.env.0 += 1;
        if self.env.0 >= p { self.env.0 = 0; if !self.hold { self.env.1 += 1 } }
        let shape = self.r[13] as u32;
        if self.env.1 >= 32 && (shape & 8 == 0 || shape & 1 != 0) { self.hold = true }
        let (round, k) = (self.env.1 / 32, self.env.1 % 32);
        let level = if self.hold { if shape & 8 != 0 && (shape >> 1 ^ shape >> 2) & 1 != 0 { 31 } else { 0 } } else if (shape >> 2 & 1 != 0) != (shape & 2 != 0 && round & 1 != 0) { k } else { 31 - k };
        self.half = !self.half;
        if self.half {
            let np = (self.r[6] as u32 & 31).max(1);
            self.noise.0 += 1;
            if self.noise.0 >= np { self.noise.0 = 0; let n = self.noise.1; self.noise.1 = n >> 1 | ((n ^ n >> 3) & 1) << 16 }
        }
        let mut v = 0.0;
        for c in 0..3 {
            let p = self.period(2 * c, 12);
            self.tone[c].0 += 1;
            if self.tone[c].0 >= p { self.tone[c] = (0, !self.tone[c].1) }
            let mix = self.r[7] >> c;
            if (self.tone[c].1 || mix & 1 != 0) && (self.noise.1 & 1 != 0 || mix & 8 != 0) {
                let a = self.r[8 + c] as u32;
                let l = if a & 16 != 0 { level } else if a & 15 == 0 { 0 } else { (a & 15) * 2 + 1 };
                if l > 1 { v += 2f32.powf((l as f32 - 31.0) / 4.0) }
            }
        }
        v / 3.0
    }
}

#[no_mangle]
pub unsafe extern "C" fn ym2149(log: *const [u32; 3], n: u32, out: *mut f32, count: u32, rate: f64) {
    let mut chip = Psg { r: [0; 16], tone: [(0, false); 3], noise: (0, 1), env: (0, 0), hold: true, half: false };
    let mut due = 0.0;
    play(&mut chip, log, n, count, rate, Psg::write, |c, k| {
        due += 250000.0 / rate;
        let steps = due as u32;
        due -= steps as f64;
        *out.add(k) = (0..steps).map(|_| c.step()).sum::<f32>() / steps as f32
    })
}

/// RF5C68 (FM Towns), a reloj/384: registros 0-8 y, desde 0x1000, la ventana de 4 KB de su memoria. Estéreo.
struct Rf5 { ram: Vec<u8>, ch: [[u8; 7]; 8], at: [u32; 8], ctl: u8, sel: usize, bank: usize, off: u8 }
impl Rf5 {
    fn write(&mut self, reg: u32, v: u32) {
        let v8 = v as u8;
        match reg {
            0..=6 => self.ch[self.sel][reg as usize] = v8,
            7 => { self.ctl = v8; if v & 64 != 0 { self.sel = v as usize & 7 } else { self.bank = v as usize & 15 } }
            8 => { for c in 0..8 { if self.off >> c & 1 != 0 && v >> c & 1 == 0 { self.at[c] = (self.ch[c][6] as u32) << 19 } } self.off = v8 }
            _ => self.ram[self.bank << 12 | reg as usize & 0xFFF] = v8,
        }
    }
    fn sample(&mut self) -> (f32, f32) {
        let mut mix = [0i32; 2];
        if self.ctl & 128 != 0 {
            for c in 0..8 {
                if self.off >> c & 1 != 0 { continue }
                let r = self.ch[c];
                let mut v = self.ram[self.at[c] as usize >> 11 & 0xFFFF];
                if v == 255 {
                    self.at[c] = (r[4] as u32 | (r[5] as u32) << 8) << 11;
                    v = self.ram[self.at[c] as usize >> 11];
                    if v == 255 { continue }
                }
                self.at[c] = self.at[c].wrapping_add(r[2] as u32 | (r[3] as u32) << 8) & 0x7FF_FFFF;
                for (side, m) in mix.iter_mut().enumerate() {
                    let a = (v as i32 & 127) * r[0] as i32 * (r[1] as i32 >> (4 * side) & 15) >> 5;
                    *m += if v & 128 != 0 { a } else { -a }
                }
            }
        }
        (mix[0] as f32 / 32768.0, mix[1] as f32 / 32768.0)
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf5c68(log: *const [u32; 3], n: u32, out: *mut f32, count: u32, rate: f64) {
    let mut chip = Rf5 { ram: vec![0; 65536], ch: [[0; 7]; 8], at: [0; 8], ctl: 0, sel: 0, bank: 0, off: 255 };
    play(&mut chip, log, n, count, rate, Rf5::write, |c, k| (*out.add(2 * k), *out.add(2 * k + 1)) = c.sample())
}
