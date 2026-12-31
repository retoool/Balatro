/* Lua <-> JS bridge backed by the real Lua 5.4 VM compiled to WebAssembly (wasmoon).
 * Exposes the same LuaHost API as before but registers raw C-function wrappers so
 * hot native calls avoid wasmoon's generic argument/table conversion overhead. */
(function (root) {
  'use strict';
  const T = { NIL: 0, BOOL: 1, NUM: 3, STR: 4, TABLE: 5 };

  const __decoder = typeof TextDecoder !== 'undefined' ? new TextDecoder('utf-8') : null;
  function decodeCStr(M, ptr) {
    const u8 = M.HEAPU8;
    let end = ptr;
    while (u8[end] !== 0) end++;
    if (__decoder) return __decoder.decode(u8.subarray(ptr, end));
    let out = '';
    for (let i = ptr; i < end; i++) out += String.fromCharCode(u8[i]);
    return out;
  }

  function toJS(lua, L, i, depth) {
    const M = lua.module;
    const idx = i < 0 ? M._lua_gettop(L) + i + 1 : i;
    switch (M._lua_type(L, idx)) {
      case T.NIL: return undefined;
      case T.BOOL: return !!M._lua_toboolean(L, idx);
      case T.NUM: return M._lua_tonumberx(L, idx, 0);
      case T.STR: return decodeCStr(M, M._lua_tolstring(L, idx, 0));
      case T.TABLE: {
        if ((depth || 0) > 4) return undefined;
        const n = M._lua_rawlen(L, idx);
        const out = new Array(n);
        for (let k = 1; k <= n; k++) {
          M._lua_rawgeti(L, idx, BigInt(k));
          out[k - 1] = toJS(lua, L, -1, (depth || 0) + 1);
          M._lua_settop(L, -2);
        }
        return out;
      }
      default: return undefined;
    }
  }

  function pushJS(lua, L, v) {
    const M = lua.module;
    if (v === undefined || v === null) M._lua_pushnil(L);
    else if (typeof v === 'number') {
      if (Number.isInteger(v)) M._lua_pushinteger(L, BigInt(v));
      else M._lua_pushnumber(L, v);
    }
    else if (typeof v === 'boolean') M._lua_pushboolean(L, v ? 1 : 0);
    else if (typeof v === 'string') lua.lua_pushstring(L, v);
    else if (Array.isArray(v)) {
      M._lua_createtable(L, v.length, 0);
      for (let k = 0; k < v.length; k++) {
        pushJS(lua, L, v[k]);
        M._lua_rawseti(L, -2, BigInt(k + 1));
      }
    } else M._lua_pushnil(L);
  }

  class Multi { constructor(values) { this.values = values; } }

  class LuaHost {
    static async prepare(wasmUrl) {
      if (root.__atbWasmoonModule) return;
      const factory = new root.wasmoon.LuaFactory(wasmUrl);
      root.__atbWasmoonModule = await factory.getLuaModule();
    }

    constructor() {
      if (!root.__atbWasmoonModule) throw new Error('wasmoon Lua module not prepared');
      const W = root.wasmoon;
      this.engine = new W.LuaEngine(root.__atbWasmoonModule, {
        openStandardLibs: true,
        injectObjects: false,
        enableProxy: false,
      });
      this.global = this.engine.global;
      this.lua = this.global.lua;
      this.L = this.global.address;
      this.REG = W.LUA_REGISTRYINDEX;
      this._ptrs = [];
      this.closed = false;
      this.lua.lua_createtable(this.L, 0, 64);
      this.lua.lua_setglobal(this.L, '__js');
    }

    _native(fn) {
      const lua = this.lua;
      const arity = fn.length;
      const ptr = lua.module.addFunction((L2) => {
        let r;
        try {
          switch (arity) {
            case 0: r = fn(); break;
            case 1: r = fn(toJS(lua, L2, 1, 0)); break;
            case 2: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0)); break;
            case 3: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0)); break;
            case 4: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0)); break;
            case 5: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0)); break;
            case 6: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0)); break;
            case 7: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0)); break;
            case 8: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0)); break;
            case 9: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0)); break;
            case 10: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0)); break;
            case 11: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0)); break;
            case 12: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0), toJS(lua, L2, 12, 0)); break;
            case 13: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0), toJS(lua, L2, 12, 0), toJS(lua, L2, 13, 0)); break;
            case 14: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0), toJS(lua, L2, 12, 0), toJS(lua, L2, 13, 0), toJS(lua, L2, 14, 0)); break;
            default: {
              const n = lua.lua_gettop(L2);
              const args = new Array(n);
              for (let i = 0; i < n; i++) args[i] = toJS(lua, L2, i + 1, 0);
              r = fn.apply(null, args);
              break;
            }
          }
        } catch (e) {
          lua.lua_pushstring(L2, 'js error in ' + fn.name + ': ' + (e && e.stack || e));
          return lua.lua_error(L2);
        }
        if (r instanceof Multi) {
          for (const v of r.values) pushJS(lua, L2, v);
          return r.values.length;
        }
        if (r === undefined) return 0;
        pushJS(lua, L2, r);
        return 1;
      }, 'ii');
      this._ptrs.push(ptr);
      return ptr;
    }

    /* Register a native in the `__js` table. Lua-visible name is passed via `name`. */
    def(name, fn) {
      const lua = this.lua, L = this.L;
      const top = lua.lua_gettop(L);
      try {
        lua.lua_getglobal(L, '__js');
        lua.lua_pushcclosure(L, this._nativeWithName(name, fn), 0);
        lua.lua_setfield(L, -2, name);
      } finally {
        lua.lua_settop(L, top);
      }
    }

    _nativeWithName(name, fn) {
      const lua = this.lua;
      const arity = fn.length;
      const ptr = lua.module.addFunction((L2) => {
        let r;
        try {
          switch (arity) {
            case 0: r = fn(); break;
            case 1: r = fn(toJS(lua, L2, 1, 0)); break;
            case 2: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0)); break;
            case 3: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0)); break;
            case 4: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0)); break;
            case 5: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0)); break;
            case 6: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0)); break;
            case 7: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0)); break;
            case 8: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0)); break;
            case 9: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0)); break;
            case 10: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0)); break;
            case 11: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0)); break;
            case 12: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0), toJS(lua, L2, 12, 0)); break;
            case 13: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0), toJS(lua, L2, 12, 0), toJS(lua, L2, 13, 0)); break;
            case 14: r = fn(toJS(lua, L2, 1, 0), toJS(lua, L2, 2, 0), toJS(lua, L2, 3, 0), toJS(lua, L2, 4, 0), toJS(lua, L2, 5, 0), toJS(lua, L2, 6, 0), toJS(lua, L2, 7, 0), toJS(lua, L2, 8, 0), toJS(lua, L2, 9, 0), toJS(lua, L2, 10, 0), toJS(lua, L2, 11, 0), toJS(lua, L2, 12, 0), toJS(lua, L2, 13, 0), toJS(lua, L2, 14, 0)); break;
            default: {
              const n = lua.lua_gettop(L2);
              const args = new Array(n);
              for (let i = 0; i < n; i++) args[i] = toJS(lua, L2, i + 1, 0);
              r = fn.apply(null, args);
              break;
            }
          }
        } catch (e) {
          lua.lua_pushstring(L2, 'js error in ' + name + ': ' + (e && e.stack || e));
          return lua.lua_error(L2);
        }
        if (r instanceof Multi) {
          for (const v of r.values) pushJS(lua, L2, v);
          return r.values.length;
        }
        if (r === undefined) return 0;
        pushJS(lua, L2, r);
        return 1;
      }, 'ii');
      this._ptrs.push(ptr);
      return ptr;
    }

    run(src, chunkname) {
      const lua = this.lua, L = this.L;
      const top = lua.lua_gettop(L);
      try {
        const size = lua.module.lengthBytesUTF8(src);
        const buf = lua.module._malloc(size + 1);
        try {
          lua.module.stringToUTF8(src, buf, size + 1);
          const st = lua.luaL_loadbufferx(L, buf, size, '=' + (chunkname || 'chunk'), null);
          if (st !== 0) {
            const msg = lua.lua_tolstring(L, -1, null);
            lua.lua_pop(L, 1);
            throw new Error(msg || ('lua load error ' + st));
          }
        } finally {
          lua.module._free(buf);
        }
        const st = lua.lua_pcallk(L, 0, 0, 0, 0, null);
        if (st !== 0) {
          const msg = lua.lua_tolstring(L, -1, null);
          lua.lua_pop(L, 1);
          throw new Error(msg || ('lua error ' + st));
        }
      } finally {
        lua.lua_settop(L, top);
      }
    }

    ref() {
      return this.lua.luaL_ref(this.L, this.REG);
    }

    getGlobalRef(name) {
      const lua = this.lua, L = this.L;
      lua.lua_getglobal(L, name);
      return lua.luaL_ref(L, this.REG);
    }

    callRef(ref, ...args) {
      const lua = this.lua, L = this.L, M = lua.module;
      const top = M._lua_gettop(L);
      try {
        M._lua_rawgeti(L, this.REG, BigInt(ref));
        for (const a of args) pushJS(lua, L, a);
        const st = M._lua_pcallk(L, args.length, 1, 0, 0, 0);
        if (st !== 0) {
          const msg = decodeCStr(M, M._lua_tolstring(L, -1, 0));
          M._lua_settop(L, -2);
          throw new Error(msg || ('lua call error ' + st));
        }
        return toJS(lua, L, -1, 0);
      } finally {
        M._lua_settop(L, top);
      }
    }

    setGlobalFn(name, fn) {
      const lua = this.lua, L = this.L;
      const top = lua.lua_gettop(L);
      try {
        lua.lua_pushcclosure(L, this._native(fn), 0);
        lua.lua_setglobal(L, name);
      } finally {
        lua.lua_settop(L, top);
      }
    }

    close() {
      if (this.closed) return;
      this.closed = true;
      const lua = this.lua;
      try { this.global.close(); } catch (e) { /* ignore */ }
      for (const p of this._ptrs) {
        try { lua.module.removeFunction(p); } catch (e) { /* ignore */ }
      }
      this._ptrs.length = 0;
    }
  }

  LuaHost.multi = (...values) => new Multi(values);
  root.ATBLuaHost = LuaHost;
})(typeof window !== 'undefined' ? window : globalThis);
