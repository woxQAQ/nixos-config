import fs from "node:fs";
import { Socket } from "node:net";

// Strip this preload from BUN_OPTIONS immediately so child Bun processes
// spawned by Pi tools (such as `bun test`) inherit the caller's clean env.
if (process.env.RAFT_PI_PREV_BUN_OPTIONS !== undefined) {
  process.env.BUN_OPTIONS = process.env.RAFT_PI_PREV_BUN_OPTIONS;
  delete process.env.RAFT_PI_PREV_BUN_OPTIONS;
} else {
  delete process.env.BUN_OPTIONS;
}

// Bun 1.x bug: `new net.Socket({ fd, readable: true, writable: true })` handles
// `stats.isSocket() && options.readable !== true` but omits the `readable: true`
// branch, leaving pre-connected socketpair descriptors (such as Raft/OAR's fd 3
// credential pipe) with `_handle === null` and failing writes with
// `ERR_SOCKET_CLOSED`. If a future Bun version populates `_handle`, every hook
// below defers to the native implementation.
const kFdState = Symbol("raftPreopenedSocketFd");
let constructingSocket = null;

const origOn = Socket.prototype.on;
Socket.prototype.on = function (event, listener) {
  if (event === "end" && listener?.name === "onSocketEnd" && this._handle === null) {
    constructingSocket = this;
    queueMicrotask(() => {
      if (constructingSocket === this) constructingSocket = null;
    });
  }
  return origOn.call(this, event, listener);
};

const origFstatSync = fs.fstatSync;
fs.fstatSync = function (fd, options) {
  const sock = constructingSocket;
  constructingSocket = null;
  const stats =
    options === undefined ? origFstatSync.call(this, fd) : origFstatSync.call(this, fd, options);
  if (
    sock !== null &&
    sock._handle === null &&
    typeof fd === "number" &&
    stats.isSocket() &&
    sock._readableState?.readable !== false
  ) {
    sock[kFdState] = {
      fd,
      reading: false,
      referenced: true,
      closed: false,
      pollTimer: null,
    };
  }
  return stats;
};

function getFdState(sock) {
  return sock._handle === null ? sock[kFdState] : undefined;
}

function pumpSocket(sock, state) {
  if (state.reading || state.closed || sock.destroyed || !state.referenced) return;
  state.reading = true;
  const buf = Buffer.allocUnsafe(16384);
  fs.read(state.fd, buf, 0, buf.length, null, (err, bytesRead) => {
    state.reading = false;
    if (state.closed || sock.destroyed) return;
    if (err) {
      if (err.code === "EAGAIN" || err.code === "EWOULDBLOCK" || err.code === "EINTR") {
        if (state.referenced) {
          state.pollTimer = setTimeout(() => {
            state.pollTimer = null;
            pumpSocket(sock, state);
          }, 2);
        }
        return;
      }
      sock.destroy(err);
      return;
    }
    if (bytesRead === 0) {
      sock.push(null);
      return;
    }
    const more = sock.push(buf.subarray(0, bytesRead));
    if (more && state.referenced) {
      pumpSocket(sock, state);
    }
  });
}

const origRef = Socket.prototype.ref;
Socket.prototype.ref = function () {
  const state = getFdState(this);
  if (!state) return origRef.call(this);
  state.referenced = true;
  pumpSocket(this, state);
  return this;
};

const origUnref = Socket.prototype.unref;
Socket.prototype.unref = function () {
  const state = getFdState(this);
  if (!state) return origUnref.call(this);
  state.referenced = false;
  if (state.pollTimer !== null) {
    clearTimeout(state.pollTimer);
    state.pollTimer = null;
  }
  return this;
};

const origRead = Socket.prototype._read;
Socket.prototype._read = function (size) {
  const state = getFdState(this);
  if (!state) return origRead.call(this, size);
  pumpSocket(this, state);
};

const origWrite = Socket.prototype._write;
Socket.prototype._write = function (chunk, encoding, callback) {
  const state = getFdState(this);
  if (!state) return origWrite.call(this, chunk, encoding, callback);
  if (state.closed) {
    callback(Object.assign(new Error("Socket is closed"), { code: "ERR_SOCKET_CLOSED" }));
    return;
  }
  const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk, encoding);
  let offset = 0;
  const step = () => {
    fs.write(state.fd, buf, offset, buf.length - offset, null, (err, written) => {
      if (err) {
        if (err.code === "EAGAIN" || err.code === "EWOULDBLOCK" || err.code === "EINTR") {
          setTimeout(step, 1);
          return;
        }
        callback(err);
        return;
      }
      offset += written;
      if (offset < buf.length) step();
      else callback(null);
    });
  };
  step();
};

const origDestroy = Socket.prototype._destroy;
Socket.prototype._destroy = function (err, callback) {
  const state = getFdState(this);
  if (!state) return origDestroy.call(this, err, callback);
  if (state.closed) {
    callback(err);
    return;
  }
  state.closed = true;
  if (state.pollTimer !== null) {
    clearTimeout(state.pollTimer);
    state.pollTimer = null;
  }
  fs.close(state.fd, () => {
    callback(err);
    process.nextTick(() => this.emit("close", Boolean(err)));
  });
};
