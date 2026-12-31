# Ghoti.io (it's pronounced "[Fish](https://en.wikipedia.org/wiki/Ghoti)")

This is a suite of cross-platform C libraries.

There are also puns.  Please forgive me.

Clone the libraries, build them, and build this manual from
[Getting Started](@ref getting_started).

## Libraries

| Library | What it implements |
| --- | --- |
| [Archive](@ref archive) | Tar, zip, 7z, ar, cpio and shar, read and written without the reader or writer touching the filesystem, with member names classified rather than rewritten. GNU sparse and multi-volume tar; every zip method `compress` has, ZipCrypto and WinZip AES, zip64, zip from a pipe, split and self-extracting zips and 7z. An opt-in `fs.h` opens by path, extracts, packs, and updates an archive by rewriting it or appending in place. |
| [Audio](@ref audio) | WAV, AIFF, and FLAC, read and written, with tags and cover art; MPEG audio and Vorbis, read; Opus identified. |
| [Bridge-tang-wasm](@ref bridge-tang-wasm) | Tang value types and natives written in WebAssembly: a module's exports become the operations of a Tang type registry and the natives of a library, which interpreted and compiled Tang call as they call types written in C. One instance per runtime-core context, values crossing as checked tokens, granted `tang.v1` imports, and calls back into Tang that keep the Wasm frames across a pause. Depends on CUtil, runtime-core, runtime-heap, runtime-jit, lang-tang and lang-wasm. |
| [Certificate](@ref certificate) | Strict DER, PEM, PKCS#8 and PKCS#12; X.509 with path validation and issuance, a certificate revocation list, and a basic OCSP response; and what a verifier builds on them: a trust store, path building, RFC 9525 name verification and private keys that sign by scheme. |
| [Certificate Fetch](@ref certificate-fetch) | The evidence that a certificate is not revoked, fetched while a TLS handshake waits: OCSP responses and revocation lists over plain HTTP, from the addresses a policy allows, shared between handshakes and bounded in time and size. For a server that checks its clients and a client that checks its server. Depends on CUtil, Certificate, TLS, HTTP and Net. |
| [Chron](@ref chron) | Civil time, calendars, instants, durations, time zones, and the text formats for them. |
| [CJelly](@ref cjelly) | A Vulkan GUI: native windows, and a renderer for panels, an image, and a Wavefront model. |
| [Color](@ref color) | A colour engine: a colour described exactly, an ICC profile parsed and written, and samples transformed between two spaces, including CMYK LUT profiles and PQ/HLG. |
| [Compress](@ref compress) | Deflate, zlib, gzip, Brotli, LZ4, LZW, RLE, and zstd. |
| [CTang](@ref ctang) | A template language for a host program, with an x86-64 JIT and a bytecode fallback. |
| [CUtil](@ref cutil) | An allocator, containers, checked arithmetic, threads, and the filesystem. |
| [Defiant Core](@ref defiant-core) | The Defiant request context, fiber scheduler, offload pool, and yield watchdog; it coordinates tenant work with the storage port. |
| [Defiant Storage](@ref defiant-storage) | The Defiant storage port: declared entity types with one linear revision history each, drafts, a typed query form, records, counters and an outbox in the same write, logical snapshots, the blind index, a key store port, and tenant-scoped serializable writes. |
| [Defiant Storage Memory](@ref defiant-storage-memory) | An in-memory backend for the Defiant storage port, whose entity queries are answered by the port's reference scan. |
| [Defiant Storage Postgres](@ref defiant-storage-postgres) | A Postgres backend for the Defiant storage port over libpq, with a schema per tenant, a pool that carries no tenant state, and index builds outside the step that declares them. |
| [Defiant Storage SQL](@ref defiant-storage-sql) | The engine-independent part of every SQL backend for the Defiant storage port: the schema a declaration becomes, additive schema steps, every statement, and the query compiler, with every value bound. |
| [Defiant Storage SQLite](@ref defiant-storage-sqlite) | A SQLite backend for the Defiant storage port, with one database file per tenant and forward-only schema steps. |
| [Defiant Test](@ref defiant-test) | The milestone harness for isolation, access control, erasure, backend round trips, unsafe-list linting, and rendered-id scanning. |
| [Defiant Web](@ref defiant-web) | The HTTP/1.1 adapter for Defiant, including readiness endpoints and server-rendered administration pages. |
| [DNS](@ref dns) | A DNS message codec: queries and responses as bytes in and bytes out, with no I/O. A scaffold so far: it reports its version, and nothing is encoded or decoded. Depends on CUtil. |
| [DNS Client](@ref dns-client) | A DNS stub resolver over the DNS codec and Net, for the MX and TXT lookups an operating system's resolver does not do, and a resolver Net can dial through. A scaffold so far: it reports its version, and nothing is resolved. Depends on CUtil. |
| [Font](@ref font) | sfnt outlines (`glyf` and CFF) and Type 1, rasterised to coverage, plus the bitmap formats PCF, BDF, PSF, and Unifont hex. |
| [HTTP](@ref http) | An HTTP/1.1 and HTTP/2 codec and WebSocket connection model over caller-owned bytes; it performs no socket, file, clock, or thread operations. |
| [HTTP Client](@ref http-client) | An HTTP client over the HTTP codec and Net's connections. It makes HTTP/1.1 and HTTP/2 requests and opens WebSockets, with or without TLS, directly or through HTTP and SOCKS5 proxies, and keeps connections to use again. It follows redirects, signs in with Basic, Bearer and Digest, and decompresses what it is sent. It can keep cookies, remembers which hosts ask for TLS, and can cache responses. Depends on CUtil, Security, Unicode, Compress, Certificate, TLS, Chron, HTTP, Net and Certificate Fetch. |
| [HTTP Server](@ref http-server) | An HTTP/1.1, HTTP/2 and WebSocket server over the HTTP codec and Net, in the clear or over TLS 1.2 and 1.3, directly or behind proxies: timeouts and limits on what a peer controls, one memory budget, requests answered from any thread or a fiber, draining, reload, counts and reports. Client certificates with revocation checks, and early data, when asked for. Depends on CUtil, Certificate, TLS, HTTP, Net and Certificate Fetch. |
| [Image](@ref image) | PNG, including APNG, JPEG, BMP, GIF, ICO, WebP, and TIFF. |
| [Lang-ecmascript](@ref lang-ecmascript) | An ECMAScript (JavaScript) engine for embedding, on the language runtime stack, targeting ECMA-262 17th edition (ECMAScript 2026) with Annex B. Scaffolding so far: the engine registers with a runtime-core context and reports its version and target edition; the parser, compiler and interpreter come next. Depends on CUtil and runtime-core. |
| [Lang-tang](@ref lang-tang) | The Tang engine of the language runtime stack, replacing CTang: the parser and syntax tree ported from CTang, a compiler and interpreter that run a template or a script under fuel, memory and depth budgets, a host API (libraries, an error list, template calls with budget scopes, values the host builds, handles, an output sink, and host-defined value types whose callbacks may call guest code), the divergence ledger, the oracle that compares it with CTang and a check that every host capability CTang offered is accounted for, and a `tang` command that runs what it parses and, with `--dap`, serves a debugger. A web-server example serves templates one context per request and lets a template be stepped over the Debug Adapter Protocol. The library depends on runtime-jit for its baseline JIT, which compiles hot integer, boolean and float code, calls, templates and every operation on a host-defined value to machine code and returns to the interpreter's exact frame when a guard fails (`JIT=no` builds the interpreter-only engine, which links nothing of it); a paused or new execution can be frozen into a snapshot and restored into a fresh context on any thread to finish as an uninterrupted run does, so many contexts can start from one warmed-up state; it does not depend on the debugger, and the command and the example do, through runtime-debug. |
| [Lang-wasm](@ref lang-wasm) | A WebAssembly decoder, validator, interpreter and baseline JIT on runtime-core, with an embedder API for modules, instances, imports, exports, policy limits and snapshots. The pinned specification suite exercises both execution tiers; a pinned real-program corpus compares them with native programs and an independent engine. Depends on CUtil, runtime-core and runtime-jit; its tests also need runtime-heap, runtime-debug and security. |
| [Layout](@ref layout_library) | Box layout: block and inline, flex, grid and table layout of a styled document into positioned fragments. A stub so far: it reports its version, and nothing is laid out. |
| [Layout Inline](@ref layout-inline) | Line and paragraph layout: line breaking, bidirectional ordering, justification, hyphenation, vertical text, annotations, columns and exclusions, over `font`'s shaping. |
| [Layout Paint](@ref layout-paint) | The painting of a layout's fragments into a shape-scene list. A stub so far: it reports its version, and nothing is painted. |
| [Locale](@ref locale) | CLDR locale data for the other libraries, one pinned release compiled in. So far the root locale's numbers, list patterns and Gregorian date names and patterns, the root collation table, and the locale-independent tables. Depends on CUtil, and on Chron, whose date formatter it gives the root names to; its tests use Unicode. |
| [Markup](@ref markup) | The document model: CSS with its object model and Typed OM, HTML, XML, the tree HTML and XML build, the Web Animations model, and the Encoding Standard. |
| [Math](@ref math) | Deterministic elementary functions for `double`, with the same result bits across supported hosts and measured error within one ulp. |
| [Model](@ref model_library) | Wavefront OBJ and MTL, STL in both spellings, and Geomview OFF. |
| [Net](@ref net) | The connection layer of the network libraries: dialing by name or address through a pluggable resolver, listening, byte streams, deadlines, a memory budget, TLS in both roles, fibers, pools of kept connections, and a scripted peer to test a protocol on, with nothing specific to one protocol. No dialing through a proxy. Depends on CUtil, Security and TLS. |
| [PDF](@ref pdf) | The PDF document: reads and repairs files, changes them, merges and splits them, and saves them; annotations, forms and attachments; password and public-key encryption; signs, checks signatures and judges signers; checks against PDF/A and PDF/UA. Depends on CUtil, Security, Certificate, Unicode, Chron, Compress, Math and Markup. |
| [PDF Scene](@ref pdf-scene) | PDF pages as display lists, and display lists as page content, including tagged, PDF/A and PDF/UA output; extracts and searches text. Depends on PDF, Shape Scene, Shape Geometry, Font, Image, Color, Unicode, Math and CUtil. |
| [URL](@ref url_library) | Web addresses as browsers read them: the URL Standard and the URL Pattern Standard, with origins and URL-encoded forms. Depends on CUtil, Unicode and Regex. |
| [Regex](@ref regex) | Regular expressions. Which of the eighteen named dialects compile is measured with the rest of the figures below. |
| [Runtime-core](@ref runtime-core) | The core of the language runtime stack: the execution context and the frame protocol that engines run on. The version, the result vocabulary, the execution context and the frame protocol, and the gates that keep its layering, and, for the JIT, reference-counted compiled code and a reader and writer of a native frame by its metadata, and, for snapshots, hooks on a key and an immutable, reference-counted snapshot of a paused or idle context that is restored atomically, and a sampling profiler that counts, by source location, where a running guest is at its polls (self and inclusive), driven by a request or an optional timer thread. |
| [Runtime-debug](@ref runtime-debug) | The debugger of the language runtime stack: one debug model of breakpoints, stepping and the state of a stop, attached to a runtime-core context, and a Debug Adapter Protocol adapter over a transport the host binds, so an editor such as VS Code can stop a program at a line and show its stack and variables. |
| [Runtime-heap](@ref runtime-heap) | The collector of the language runtime stack: a precise, non-moving mark and sweep heap that attaches to a runtime-core context, with objects described by type descriptors, roots, handles, pins and an arena mode. It works for a C program with no engine, it can write an image of the objects a context reaches, with no address in it, and instantiate it into a fresh heap, and it can say why an object is still alive: the shortest chain of references from a root. |
| [Runtime-jit](@ref runtime-jit) | The baseline JIT of the language runtime stack: a low-level IR with a builder, a verifier and a printer, an x86-64 backend (System V, and Microsoft x64 with its unwind information registered) and an arm64 backend, each with its own assembler, and the stack maps and deoptimization records it emits in runtime-core's format, in pages taken from a context's counting page provider and never writable and executable at once. |
| [Security](@ref security_library) | SHA-256, SHA-384, SHA-512, SHA-1, and MD5, with HMAC, HKDF, and PBKDF2; AES, ChaCha20-Poly1305, Triple DES, RC2, and RC4; X25519, Ed25519, P-256, P-384, and RSA; Argon2, scrypt, and bcrypt; and DER, PEM, PKCS#8, PKCS#12, X.509, a certificate revocation list, and a basic OCSP response. |
| [Shape CPU](@ref shape-cpu) | The shape family’s CPU rasterizer scaffold, with deterministic floating-point build rules and its shared test gates. |
| [Shape DXF](@ref shape-dxf) | A DXF writer sink for the shape family: a scene's list written as an ASCII DXF drawing, with what it cannot write reported rather than dropped. |
| [Shape Geometry](@ref shape-geometry) | The shape family’s path, transform, and flattening scaffold, with deterministic floating-point build rules and its shared test gates. |
| [Shape Scene](@ref shape-scene) | The shape family’s waist (interned resources and transient lists) and the retained scene above it (immutable versions, edits, stable IDs, merge, diff and damage), with deterministic floating-point build rules and its shared test gates. |
| [Text](@ref text_library) | JSON, including JSON Schema, and CSV, YAML, TOML, and INI. |
| [TLS](@ref tls) | TLS 1.3 as a state machine over buffers, for both roles, with no I/O and no clock: the record layer over a byte stream, or handshake messages by epoch with the traffic secrets for QUIC; session tickets and resumption, and early data. Built on Certificate and Security. |
| [Unicode](@ref unicode) | Character properties, the four normalisation forms, segmentation, the bidirectional algorithm, case mapping, and character names. |
| [Vector](@ref vector) | Vector formats read into a typed document and lowered into the shape family's scene, so one drawing serves the CPU rasterizer, GPU sinks, writers and toolpaths. SVG first, scored against the resvg test suite; the figure is measured with the rest below. |
| [Vendor SQLite](@ref vendor-sqlite) | The pinned SQLite 3.53.4 amalgamation built as a suite library, exposing the upstream `sqlite3_*` API through pkg-config. |

The size of each library, the tests its build lists, and the versions its
checks are pinned to are on the [measured](@ref suite_measured) page. They
are read when this manual is built.

## A Personal Note

This suite exists because I wanted to make it.  I enjoy lower-level programming
and like building things that compose well together.  It's written in C simply
because I like C.  I like other languages, too.

I'm releasing the libraries as LGPL-3.0-only.  The libraries are intended to be
cross-platform (Widows and Linux, but hopefully Mac, too, if someone gives me a
Mac), and the headers are usable from C++.

If you want to use parts of this library in some way other than the copyleft
license, then I would consider relicensing under a proprietary license for a
fee.  If you wish to contact me, write to me using my gmail address.  The first
part of it is `pennycuff.c`.

## Compiling Into Your Project

I have tried to make it easy to incorporate into your own programs (otherwise,
what's the point?).  Once a library is installed, a program links what it needs
through `pkg-config`:

```
pkg-config --cflags --libs ghoti.io-text-0
```

The module name is `ghoti.io-<library>-<major>`. The libraries share that
major, so one suffix names the whole suite.

Most of the Ghoti.io libraries only need the C standard library and other
libraries from this suite.  Some libraries, however are more difficult.  A GUI,
for example, requires vendor specialization, and I don't know how to get around
that.  So CJelly, to name one, must link to Vulkan and X11 on Linux.

## Artificial Intelligence

Yes, I used AI to help with development.  And, I wrote huge parts of it myself
before AI invaded programming.  None of it is hands-off.  I have invested in
this project both monitarily and with untold personal hours of work.  It's not
slop, and I will defend that.

AI doesn't create perfect software, but neither do I.  I **will** claim, though,
that the software that I have produced is better when I use AI than if either
one (AI or myself) had done it without the other.

I will say this: one of the pleasures of working with AI is that it will
*consistently* do the things that I might forget because of the tedium.  Asan,
UBsan, Tsan, Fuzzing, Soaking... the AI won't complain, and the project as a
whole is better because of it.
