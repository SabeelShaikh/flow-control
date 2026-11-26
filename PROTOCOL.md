# Amkette XS Flow Plus: HID configuration protocol

Reverse-engineered by reading (not running) the official WebHID configurator bundle:
`app.js` (HID core: connect, `sendCommand`, checksum, macro upload, reset) and
`device.js` (Vue pages: keys/macros, DPI, performance, lighting). Code quotes are verbatim
minified snippets; one-letter names are the minifier's names. Nothing here was checked against
real hardware. Items marked **UNCERTAIN** are guesses.

Product build flags from `Xk()` in app.js: `companyName "XS Flow Plus"`, `mouseModel "default"`
(so the 10-button `DEFAULT_CONFIG_TEMPLATE` applies, not `V1000_SM809`), `lightingScheme 3` (all
8 modes), `dpiMaxLevels 7`, `dpiSupportXYIndependent false`, `powerSleepMaxTime "15"`,
`powerShowMoveWakeup false`, `powerShowMoveLighting false`, `showUpgradePanel false`,
`showSpecialKeys true`.

---

## 0. Transport

| Item | Value |
|---|---|
| Vendor ID | `0x04F3` (1267). `requestDevice({filters:[{vendorId:1267}]})` |
| Product ID | 622 = USB cable, 623 = 2.4G receiver, anything else = "BT" |
| Interface | The first HID collection set with `collections.length>2` (`B[q].collections.length>2`) |
| Command | **SET_FEATURE report ID 6**, 31 data bytes (32 bytes with the report ID) |
| Ack | **GET_FEATURE report 6**, `getUint8(1)==1` means success. Chrome's `receiveFeatureReport` DataView includes the report ID at byte 0, so byte 1 is the first data byte. |
| Status | GET_FEATURE report 5. The device then sends **input report 4** (see section 7). |

### 0.1 Building a packet (all opcodes)

```js
// app.js
a=()=>(l.value=(l.value+1)%256,l.value)                 // getNextCommandSeq, l starts at 1
$=B=>{let q=6;B.forEach((F,P)=>{q+=F}),q=q&255,B.splice(3,0,q)}   // setCheckSum
```

1. Build `[cmd, seq, b2, payload...]`.
2. Pad to **30** bytes. The pad byte depends on the opcode (see the table).
3. `checksum = (6 + sum(all 30 bytes)) & 0xFF`, where 6 is the report ID. **Insert** it at index 3.
   This shifts the payload right by one, giving 31 bytes.

So on the wire (data bytes, excluding the report ID):

```
off 0     1     2     3         4 ..... 30
    cmd   seq   b2    checksum  payload + padding
```

In this document, "payload byte k" means wire offset `4+k`.

* `seq` is a global counter: incremented and then used, mod 256. The first value sent is 2, and 0
  can occur after a wrap. The app never checks it. Most likely the firmware ignores it
  (**UNCERTAIN**).
* `b2` is `1` for single-packet commands. For multi-packet commands it is
  `(packetIndex<<4) | packetCount` (`0x02`/`0x12` = packet 0/1 of 2). This is the same scheme as
  the explicit macro code `ce<<4&240|le&15`.

### 0.2 Send and acknowledge (`sendCommand` = `C`)

```js
C=async(B,q=[],F=3)=>{... for(let P=0;P<F;P++){ ... await new Promise(I=>setTimeout(I,100+P*50));
 const L=new Uint8Array([...q]);await e.value.sendFeatureReport(B,L)} ... const D=await h(); if(!D) if(P<F-1){continue}else return!1;return D}}
h=async()=>{await new Promise(P=>setTimeout(P,60)); const F=(await e.value.receiveFeatureReport(6)).getUint8(1); return F==1}
```

* Waits 100 ms before each send (plus 50 ms per retry), then 60 ms, then reads the ack.
* Up to 3 attempts. A retry resends the **same bytes, including the same seq**.
* A failed ack only returns `false`. Most callers ignore that.

---

## 1. Opcode table

| cmd | Purpose | b2 | Pad | Payload (payload byte 0 = wire offset 4) |
|---|---|---|---|---|
| 1 | Button mapping | 1 = single packet; 0x02/0x12 = packet 0/1 of 2 | 0xFF | 9 x 3-byte button codes |
| 2 | DPI table | 0x02 (X), 0x12 (Y) | 0xFF | curLevel, enableMask, 8 x u16 LE |
| 3 | DPI-level colours | 1 | 0xFF | 8 x (R,G,B) |
| 4 | Polling rate | 1 | **0x00** | rate code |
| 5 | Lift-off distance | 1 | 0xFF | 1 or 2 (mm) |
| 6 | Lighting effect | 1 | 0xFF | 0xFF, mode, (bright<<4)\|speed, direction[, R,G,B] |
| 7 | Power | 1 | 0xFF | sleepMinutes, moveWakeup, moveLightingOff |
| 8 | Sensor advanced | 1 | 0xFF | angleSnap, motionSync, rippleControl |
| 9 | Macro header. **Built in memory but never sent** (see 3.3) | n/a | n/a | n/a |
| 15 | Factory reset | 1 | 0xFF (device.js), 0x00 (app.js variant) | 0xFF |
| 16 | Macro data chunk | (i<<4)\|n | 0x00 | len, buttonId, ≤25 data bytes |
| 17 | Erase all macros | 1 | 0x00 | 0xFF |

The app never uses opcodes 0, 10–14, or 18 and above. There is **no read/GET opcode** (see
section 8).

---

## 2. Button mapping (cmd 1)

### 2.1 Physical buttons (`DEFAULT_CONFIG_TEMPLATE.keys`, app.js `jk`)

`initMouseButtons` (`p`) turns `Object.values(template.keys)` into `mouseButtons`, in order
button1..button10. The template defaults are:

| id | name (template) | default code |
|---|---|---|
| 1 | Left click | `[16,1,0]` |
| 2 | Right click | `[16,2,0]` |
| 3 | Middle click | `[16,4,0]` |
| 4 | Forward | `[16,16,0]` |
| 5 | Back | `[16,8,0]` |
| 6 | Mode Switch | `[96,1,0]` |
| 7 | DPI cycle | `[64,1,0]` |
| 8 | Tilt Left | `[96,6,0]` |
| 9 | Tilt Right | `[96,7,0]` |
| 10 | Show Desktop | `[96,8,0]` |

**UNCERTAIN:** physical placement of ids 6–10. Wheel tilt L/R are likely 8/9. id 6 ("Mode
Switch") is probably the bottom connection-mode button. id 10 is an extra button.

### 2.2 Packet layout (device.js `Xa`, `us`, `OL`)

```js
Xa=async()=>{const z=s.value.length; z<=9?(...await us(z)):(...await OL(z)); const q=s.value.filter(ie=>ie.currentKey&&ie.currentKey.type==="macro").map(ie=>({buttonIndex:ie.id,macro:...})); q.length>0&&(...await t.sendMacroCommand(q))}
OL=async z=>{const G=[1,t.getNextCommandSeq(),2];for(let ie=0;ie<9;ie++){let Be=ie;ie===3?Be=4:ie===4&&(Be=3);const Dt=s.value[Be];
  Dt&&Dt.currentKey&&Dt.currentKey.code?G.push(...Dt.currentKey.code):G.push(255,255,255)} for(;G.length<30;)G.push(255); ...
  const q=[1,t.getNextCommandSeq(),18];for(let ie=9;ie<Math.min(z,18);ie++){... q.push(...code) / q.push(255,255,255)} for(;q.length<30;)q.push(255); ...}
```

The XS Flow Plus has 10 buttons, so the app always uses **two-packet mode**:

* **Packet A**: `[01, seq, 0x02, ck, slot0..slot8 (27 bytes)]`. Exactly 31 bytes, no padding.
  * The slot order is button ids **1, 2, 3, 5, 4, 6, 7, 8, 9**. Slots 3 and 4 are swapped
    relative to the array, so slot 3 = id 5 "Back" and slot 4 = id 4 "Forward".
* **Packet B**: `[01, seq, 0x12, ck, id10 code (3 bytes), then 0xFF padding]`. Packet B holds
  ids 10..18, in array order with no swap.
* Single-packet mode (`b2 = 1`, same swap, ≤ 9 buttons) is only used when the template has ≤ 9
  buttons. **UNCERTAIN:** what the firmware does with id 10 if you send single-packet mode to
  this mouse.
* An unassigned slot is `FF FF FF`.
* Every key change resends **all** buttons. If any button is bound to a macro, the app then also
  re-uploads all macros (erase + write, section 3).

Example (defaults, seq 7/8):
```
01 07 02 EE 10 01 00 10 02 00 10 04 00 10 08 00 10 10 00 60 01 00 40 01 00 60 06 00 60 07 00
01 08 12 71 60 08 00 FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
```

### 2.3 Function code: 3 bytes `[type, p1, p2]` (device.js lists `d,p,g,y,m,_,x`)

| type | Meaning | p1 | p2 |
|---|---|---|---|
| `0x10` (16) | Mouse button | bitmask: 1 L, 2 R, 4 M, 8 Back, 16 Forward, 32 Wheel up, 64 Wheel down | 0 |
| `0x30` (48) | Fire key / rapid fire | interval 5..255 (UI "Interval (5-255)", unit **UNCERTAIN**, likely ms) | count 0..255. 0 = keep firing while held. "Triple Fire" = `[48,50,3]`, default fire key `[48,50,0]` |
| `0x40` (64) | DPI | 1 cycle, 2 DPI+, 3 DPI− | 0 |
| `0x50` (80) | DPI lock (sniper) | n = 1..11 → DPI = 100 + 100·n (200…1200) | 0 |
| `0x60` (96) | Special | 0 Disable key, 1 Mode switch, 4 Lighting toggle, 6 Tilt left, 7 Tilt right, 8 Show desktop | 0 |
| `0x70` (112) | Keyboard key / combo | modifier bitmask: 1 Ctrl, 2 Shift, 4 Alt, 8 Win (= HID left-modifier bits) | HID keyboard usage ID (table 2.4). 0 = no key |
| `0x80` (128) | Consumer / multimedia | usage ID low byte | usage ID high byte (HID Consumer page, little-endian) |
| `0x90` (144) | Macro | `(mode<<4) \| (buttonId & 0x0F)` | repeat count |
| `FF FF FF` | Unassigned | | |

Snippets:
```js
d=[{id:"m1",...code:[16,1,0]},{id:"m2",code:[16,2,0]},{id:"m3",code:[16,4,0]},{id:"m4",nameKey:"mouse.labels.forward",code:[16,16,0]},{id:"m5",nameKey:"mouse.labels.back",code:[16,8,0]}]
p=[... {id:"m6",tripleFire,code:[48,50,3]},{id:"m7",fireKey,code:[48,50,0]},{id:"m9",TitlLeft,code:[96,6,0]},{id:"m10",TitlRight,code:[96,7,0]},{id:"m11",WheelUp,code:[16,32,0]},{id:"m12",WheelDown,code:[16,64,0]}]
m=[{dpiPlus,code:[64,2,0]},{dpiMinus,code:[64,3,0]},{dpiCycle,code:[64,1,0]}]
_=[{dpiLock value:200,code:[80,1,0]}, ... {value:1200,code:[80,11,0]}]
x=[{disableKey,code:[96,0,0]},{lightingToggle,code:[96,4,0]},{comboKey,code:[112,0,0]},{ShowDesktop,code:[96,8,0]},{ModeSwitch,code:[96,1,0]}]
// fire key dialog
code:[48,he.value.interval,he.value.count]
// combo key dialog
let z=0;R.value.modifiers.ctrl&&(z|=1),R.value.modifiers.shift&&(z|=2),R.value.modifiers.alt&&(z|=4),R.value.modifiers.win&&(z|=8); ... code:[112,z,R.value.mainKeyCode]
```

Preset keyboard shortcuts (type 0x70):

| Shortcut | Code |
|---|---|
| Copy | `[112,1,6]` (Ctrl+C) |
| Paste | `[112,1,25]` |
| Cut | `[112,1,27]` |
| Select All | `[112,1,4]` |
| New | `[112,1,17]` |
| Save | `[112,1,22]` |
| Print | `[112,1,19]` |
| Undo | `[112,1,29]` |
| Open | `[112,8,8]` (Win+E) |

The V1000 template also has `Win+D` = `[112,8,7]` and plain digits `[112,0,30..35]`.
**UNCERTAIN:** whether right-side modifier bits 0x10–0x80 work. The UI only produces 0x01–0x08.

Multimedia (type 0x80). p1/p2 are the HID Consumer usage, little-endian:

| Function | Code | Usage |
|---|---|---|
| Player | `[128,131,1]` | 0x0183 |
| Previous | `[128,182,0]` | 0xB6 |
| Next | `[128,181,0]` | 0xB5 |
| Stop | `[128,183,0]` | 0xB7 |
| Play/Pause | `[128,205,0]` | 0xCD |
| Mute | `[128,226,0]` | 0xE2 |
| Vol+ | `[128,233,0]` | 0xE9 |
| Vol− | `[128,234,0]` | 0xEA |
| Mail | `[128,138,1]` | 0x018A |
| Calculator | `[128,146,1]` | 0x0192 |
| My Computer (V1000 template) | `[128,148,1]` | 0x0194 |

**App-side guard.** At least one button must keep `[16,1,0]` (left click). `Wm` blocks any change
that would remove the last one, and `ye` restores button 1 to left click if none remains. The
firmware probably does not enforce this, so a helper must.

### 2.4 Key → HID usage table (app.js `YG`, exported as `H` and imported in device.js as `SI`)

`YG(key, keyCode, code, location)` tries, in order:

1. `KeyboardEvent.code` (map below).
2. For numpad (`location===3`): legacy `keyCode`.
3. Legacy `keyCode`.
4. `key` lowercased.

Standard USB HID Keyboard-page usages:

| Keys | Usage |
|---|---|
| `KeyA`..`KeyZ` | 4..29 |
| `Digit1`..`Digit9`, `Digit0` | 30..38, 39 |
| Enter | 40 |
| Escape | 41 |
| Backspace | 42 |
| Tab | 43 |
| Space | 44 |
| `Minus` | 45 |
| `Equal` | 46 |
| `BracketLeft` | 47 |
| `BracketRight` | 48 |
| `Backslash` | 49 |
| `Semicolon` | 51 |
| `Quote` | 52 |
| `Backquote` | 53 |
| `Comma` | 54 |
| `Period` | 55 |
| `Slash` | 56 |
| CapsLock | 57 |
| F1..F12 | 58..69 |
| PrintScreen | 70 |
| ScrollLock | 71 |
| Pause | 72 |
| Insert | 73 |
| Home | 74 |
| PageUp | 75 |
| Delete | 76 |
| End | 77 |
| PageDown | 78 |
| Right | 79 |
| Left | 80 |
| Down | 81 |
| Up | 82 |
| NumLock | 83 |
| Numpad `/` | 84 |
| Numpad `*` | 85 |
| Numpad `-` | 86 |
| Numpad `+` | 87 |
| NumpadEnter | 88 |
| Numpad1..9 | 89..97 |
| Numpad0 | 98 |
| Numpad `.` | 99 |
| `IntlBackslash` | 100 |
| ContextMenu | 101 |
| AudioVolumeMute / Up / Down | 127 / 128 / 129 |
| `NumpadComma` | 133 |
| `IntlRo` | 135 |
| `KanaMode` | 136 |
| `IntlYen` | 137 |
| `Convert` | 138 |
| `NonConvert` | 139 |
| `Lang1` / `Lang2` | 144 / 145 |
| `ControlLeft` / `ShiftLeft` / `AltLeft` / `MetaLeft` | 224 / 225 / 226 / 227 |
| `ControlRight` / `ShiftRight` / `AltRight` / `MetaRight` | 228 / 229 / 230 / 231 |

Pseudo-codes used **only inside macros**:

| Pseudo-code | Meaning |
|---|---|
| `MediaPlayPause` | 232 |
| `MediaStop` | 233 |
| `MediaPreviousTrack` | 234 |
| `MediaNextTrack` | 235 |
| `MouseLeft` | 240 |
| `MouseRight` | 241 |
| `MouseMiddle` | 242 |
| `MouseForward` | 243 |
| `MouseBack` | 244 |

Unknown keys return 0.

```js
YG=(e,t,n,o)=>{if(n){const i={KeyA:4,...,ControlLeft:224,...,MetaRight:231,...}[n];if(i!==void 0)return i} ...
 const a={...,MediaPlayPause:232,MediaStop:233,MediaPreviousTrack:234,MediaNextTrack:235,...,MouseLeft:240,MouseRight:241,MouseMiddle:242,MouseForward:243,MouseBack:244,...}
```

---

## 3. Macros

### 3.1 Binding a macro to a button (device.js `FL`)

```js
let G=1,q=0;switch(T.value.executeType){case 1:G=1,q=0;break;case 2:G=2,q=T.value.repeatCount||1;break;case 3:G=4,q=0;break}
const ie={...type:"macro",code:[144,G<<4|n.value.id&15,q],macroId:T.value.id}
```

Button code `[0x90, (mode<<4)|buttonId, repeat]`:

| UI executeType | mode nibble | repeat | Label |
|---|---|---|---|
| 1 | 1 | 0 | "Macro runs until key release" (while held) |
| 2 | 2 | 1..255 | "Macro runs specified times" (UI validates 1..255; default type 2, count 1) |
| 3 | 4 | 0 | "Macro runs until any key pressed" (toggle/loop) |

The **macro slot is the button id** (1..10). The same id goes into the button code's low nibble
and into every cmd-16 chunk. Each button therefore has at most one macro.

### 3.2 Upload sequence (app.js `T` = `sendMacroCommand`)

It runs after the cmd-1 packets, with all macro-bound buttons in one call:

1. **Erase all**: `[17, seq, 1, ck, FF, 00…]` (pad 0x00), then wait 100 ms.
   ```js
   const q=[17,a(),1,255];for(;q.length<30;)q.push(0);$(q),...await C(6,q),await new Promise(F=>setTimeout(F,100));
   ```
2. For each `{buttonIndex:P, macro:D}`, build the event byte stream `W = R(D)` (3.4) and split it
   into ≤25-byte chunks, with n = ceil(len/25) and at least 1 chunk. Each chunk is sent as:
   ```
   pre-checksum: [16, seq, (i<<4)|(n&15), 1+len_i, P, data_i[0..len_i-1], 00 pad to 31 bytes]
   wire:         [10, seq, (i<<4)|n, ck, 1+len_i, P, data..., 00...]
   ```
   Wait 120 ms between chunks.
   ```js
   for(let ce=0;ce<le;ce++){const U=[16,a()];U.push(ce<<4&240|le&15);... U.push(1+oe),U.push(P); ...push data...; for(;U.length<31;)U.push(0);$(U),...await C(6,U),await new Promise(he=>setTimeout(he,120))}
   ```

**Notes on the upload code:**

* The "length" byte counts itself plus the buttonId byte, not the length byte itself:
  `1+len` = len data bytes + 1 for the id.
* Cmd-16 packets are padded to **31 before** the checksum is inserted, so the app sends **32**
  data bytes, one more than the other commands. The extra last byte is always 0x00 and adds 0 to
  the checksum. The project's IOKit code says feature reports are 32 bytes including the ID.
  Sending the first 31 bytes is therefore most likely equivalent (**UNCERTAIN**).
* Chunk count is a 4-bit field, so the maximum is 15 chunks = 375 bytes = 125 events per macro.
  The app enforces no limit. The real firmware limit is unknown (**UNCERTAIN**).
* Because erase (17) is global, a helper that changes one macro must re-upload every bound macro.
* App bug: if a bound macro has 0 events, the loop `return`s and skips the remaining macros.

### 3.3 Opcode 9

The app builds `L=[9,144,P,actionCount, ...events]` but only sends `L[4..]` (`ae=4+ce*25`). So
`9`, `0x90`, the button id and the action count **never reach the device**. Opcode 9 is unused
on the wire. The firmware seems to infer length from the chunk length bytes (**UNCERTAIN**).

### 3.4 Event encoding (app.js `R`): 3 bytes per event

```
byte0 = (keyup ? 0x80 : 0) | typeNibble | ((delayAfter >> 8) & 0x0F)
byte1 = delayAfter & 0xFF           (delayAfter in ms, max 4095)
byte2 = code
```

| Event | typeNibble | byte2 |
|---|---|---|
| Keyboard key (code < 145) | 0x30 | HID usage |
| Modifier (code 145..231, i.e. 224..231) | 0x20 | bitmask `1<<(code&7)`: Ctrl 1, Shift 2, Alt 4, GUI 8, RCtrl 0x10, RShift 0x20, RAlt 0x40, RGUI 0x80 |
| Mouse button (240..244) | 0x10 | `1<<(code&7)`: 240 L=1, 241 R=2, 242 M=4, 243 "Forward"=8, 244 "Back"=16 |
| Code 245 / 246 / 247 | 0x40 / 0x50 / 0x60 | the code itself. **UNCERTAIN.** `YG` never produces these. |
| Pure delay | `00` | `[ (d>>8)&0x0F, d&0xFF, 00 ]` |
| Cursor move X | — | `[0x40, 0x00, int8 dx]` (left = −n) |
| Cursor move Y | — | `[0x50, 0x00, int8 dy]` (up = −n). n = 1..127. Carries no delay. |

```js
z<145?H=48:z<232?(H=32,le=[1,2,4,8,16,32,64,128][z&7]):z>=240&&z<=244?(H=16,le=[1,2,4,8,16,32,64,128][z&7]):z===245?H=64:z===246?H=80:z===247&&(H=96),I||(ne|=128),ne|=H
// delay:     q.push(z /* =I>>8&15 */),q.push(I&255),q.push(0)
// cursorMove: left/right z=64, up/down z=80, ne=±I&255; q.push(z),q.push(0),q.push(ne)
```

**Delay semantics.** On save, `Hm` folds standalone delay events into the next event's `.delay`,
capped at 4095. At encode time each key event takes `W=F[D+1].delay`, the delay of the *next*
event. So the 12-bit field means "wait this long after this action". The last event gets 0.
Pure-delay records only appear if un-normalised data is sent.

**Macro UI.** Mouse buttons can be inserted as left/right/middle only (`button:1/2/3`). Inserted
key presses default to 100 ms before keydown and 50 ms before keyup.

**Known oddities:**

* **Forward/Back swap.** In macros, 前进 (Forward) = 243 → bit 8 and 后退 (Back) = 244 → bit 16.
  Button mapping uses the opposite: Forward = 16, Back = 8. The button-mapping values match the
  HID convention (button 4 = 0x08 = Back). **UNCERTAIN:** the macro encoder probably has them
  swapped.
* **Media keys broken in macros.** Codes 232..235 fall through every branch (H=0), so they would
  be encoded as pure-delay records.

Event order is sorted by `.index`.

---

## 4. DPI

### 4.1 DPI table (cmd 2, device.js `Z`)

```js
Z=async(U,R)=>{const N=[2,t.getNextCommandSeq(),U==="x"?2:18];let W;U==="x"?W=b.value:W=a.value?w.value:b.value;
 const Y=W.indexOf(R);N.push(Y>=0?Y:U==="x"?c.value:v.value);let se=0;for(let de=0;de<e.value&&de<8;de++)se|=1<<de;N.push(se);
 for(let de=0;de<8;de++){let we=0;de<e.value&&(we=W[de]||1600);let ge=0;
  t.deviceStatus.sensorType===149||t.deviceStatus.sensorType===80?ge=Math.floor(we/50)-1:ge=Math.floor(we/100)-1;
  const ye=ge>>8&255,We=ge&255;N.push(We,ye)} for(;N.length<30;)N.push(255); ...}
ae=async()=>{await Z("x",h.value),await new Promise(U=>setTimeout(U,200)),a.value?await Z("y",d.value):await Z("y",h.value),await ee()}
```

Wire layout: `[02, seq, b2, ck, curLevel, enableMask, L0lo, L0hi, … L7lo, L7hi, FF×9]`

| Field | Meaning |
|---|---|
| b2 | `0x02` = X-axis table, `0x12` = Y-axis table. **Both are always sent**, X then (200 ms) Y, then cmd 3. With XY-independent off (this product), Y is identical to X. Most likely this is "packet 0/1 of 2" (**UNCERTAIN**). |
| curLevel | 0-based active level. Computed as `levels.indexOf(currentDPI)`, so if two levels share a DPI the first match wins (app quirk). |
| enableMask | bits 0..(count−1) set. The level count is 1..7 for this product (`dpiMaxLevels 7`, UI default 6 → `0x3F`). |
| Level value | u16 little-endian = `dpi/step − 1`. Disabled levels encode as −1 → `FF FF`. |

`step` = **50** when status `sensorType` is 149 (0x95, PAW3395) or 80 (0x50, PAW3950), otherwise
**100**. The UI slider is min 200, step 100, max = sensor max DPI.

Sensor table (app.js `Ip`):

| sensorType | Sensor | max DPI |
|---|---|---|
| 0x11 | 3311 | 12000 |
| 0x95 | 3395 | 26000 |
| 0x50 | 3950 | 30000 |
| 0x20 | 3220 | 8000 |
| 0x12 | 3212 | 4800 |
| 0x09 | 3809 | 6000 |
| 0x03 | S203 (default) | 6400 |
| 0x06 | S205 | 12800 |
| 0x70 | OM70 | 30000 |

**UNCERTAIN:** which sensor this mouse reports. Read byte 8 of status report 4.

**Selecting the current level** has no separate command. Resend cmd 2 (X and Y) with the new
`curLevel`. The device reports level changes made with the DPI button in status byte 1.

Example (6 levels 400/800/1600/3200/6400/12800, current = 2, step 100):
```
02 09 02 3D 02 3F 03 00 07 00 0F 00 1F 00 3F 00 7F 00 FF FF FF FF FF FF FF FF FF FF FF FF FF
```

### 4.2 DPI-level colours (cmd 3, device.js `ee`)

```js
ee=async()=>{const U=[3,t.getNextCommandSeq(),1],R=[...p.value];for(;R.length<8;)R.push("#ea5e56");
 for(let N=0;N<8;N++){... U.push(se,de,we)} for(;U.length<30;)U.push(255); ...}
```

Wire layout: `[03, seq, 01, ck, R0 G0 B0 … R7 G7 B7, FF FF FF]`. Always 8 colours. Index =
DPI level. Default palette: `#ea5e56 #0066ff #32aa70 #f59c25 #00dde4 #b500ec #ff6b6b #4ecdc4`.

---

## 5. Performance and power

### 5.1 Polling rate (cmd 4, **pad 0x00**)

```js
d=async()=>{const S=[4,t.getNextCommandSeq(),1];for(S.push(a.value);S.length<30;)S.push(0); ...}
```

Wire layout: `[04, seq, 01, ck, rate, 00…]`

| Rate code | Polling |
|---|---|
| 8 | 125 Hz |
| 4 | 250 Hz |
| 2 | 500 Hz |
| 1 | 1000 Hz |
| 17 (0x11) | 2000 Hz |
| 18 (0x12) | 4000 Hz |
| 20 (0x14) | 8000 Hz |

The options offered depend on status `maxReportRate`:

| maxReportRate | Options |
|---|---|
| 8 | up to 8 kHz |
| 4 | up to 4 kHz |
| 2 | up to 2 kHz |
| 1 | up to 1 kHz |
| 49 | 125/250 only (probably BT) |

Status byte 2 (`currentReportRate`) uses the same codes.

Example 1000 Hz: `04 05 01 11 01 00 …00`

### 5.2 Lift-off distance (cmd 5)

Wire layout: `[05, seq, 01, ck, lod, FF…]`. lod = 1 (1 mm) or 2 (2 mm, default).

### 5.3 Power (cmd 7)

```js
const S=[7,t.getNextCommandSeq(),1];for(S.push(u.value.sleepTime),S.push(u.value.moveWakeup?1:0),S.push(u.value.moveLighting?1:0);S.length<30;)S.push(255)
```

Wire layout: `[07, seq, 01, ck, sleepMin, moveWakeup, moveLightOff, FF…]`

| Field | Meaning |
|---|---|
| sleepMin | Sleep time in **minutes**, slider 1..15 (`powerSleepMaxTime "15"`, label "minute(s)"). Default 1. |
| moveWakeup | 1 = "Always Wake Up on Movement". Default 1. |
| moveLightOff | Labelled "Turn Off Lighting on Movement" (移动关灯效), default 0. **Tested on the XS Flow Plus (0, 1, 255, with wake on/off, cable and receiver): none stop the light dimming a few seconds after the mouse stops moving; that idle dimming is fixed in firmware.** |

`powerTimeRange` (15) is only stored, never sent. For this product the two checkboxes are hidden
(`powerShowMoveWakeup/MoveLighting false`), so the app always sends its defaults (1, 0).

### 5.4 Sensor advanced (cmd 8)

```js
D=[8,S,1,b,w,C];for(;D.length<30;)D.push(255)   // b=angleSnap, w=motionSync, C=rippleControl (0/1)
```

Wire layout: `[08, seq, 01, ck, angleSnap, motionSync, rippleControl, FF…]`. Defaults 0, 1, 0.
Sent whenever any of the three checkboxes changes.

---

## 6. Lighting (cmd 6)

```js
const L=[6,t.getNextCommandSeq(),1];L.push(255),L.push(u.value.mode);const P=m.value;let k=0,E=0;
if(P.brightness&&(k=Math.min(Math.max(u.value.brightness,1),4)<<4),P.speed&&(E=Math.min(Math.max(u.value.speed,1),3)),
L.push(k|E),L.push(u.value.direction||0),P.color){...L.push(H,Z,ee)} for(;L.length<30;)L.push(255)
```

Wire layout: `[06, seq, 01, ck, FF, mode, (bright<<4)|speed, direction, (R G B if colour), FF…]`

* Brightness is 1..4 (high nibble), speed is 1..3 (low nibble), direction is 0 forward / 1 reverse.
* A field the mode does not support is sent as 0.
* The leading `FF` is constant. It may be a zone/"all LEDs" selector (**UNCERTAIN**).

Mode capabilities (`Uy`):

| mode | name | brightness | speed | direction | color |
|---|---|---|---|---|---|
| 0 | Off | – | – | – | – |
| 1 | Rainbow flow | – | ✓ | ✓ | – |
| 2 | Breathing | – | ✓ | – | – |
| 3 | Steady | ✓ | – | – | – |
| 4 | Neon | – | ✓ | – | – |
| 5 | Marquee | – | ✓ | – | – |
| 6 | Rainbow steady | ✓ | – | – | – |
| 7 | Wave | – | ✓ | – | – |

**Colour.** `color` is `!1` for **every** mode, so the official app never sends R,G,B in cmd 6
and the picker is hidden. The colour of Steady/Breathing comes from the DPI-level colour table
(cmd 3) for the active level. **Confirmed for Breathing on 2026-11-25:** writing one colour to all 8
slots and switching to Breathing fades in that colour (Flow Control's smooth Claude alerts rely on
this). That matches this project's README
(**UNCERTAIN**: whether the firmware honours RGB bytes in cmd 6 at all).

**Per-LED / zone control: none.** There is no LED index, zone or per-key array anywhere. The only
colour data are one optional RGB triple (unused) and 8 DPI-level colours. Status byte 5
(`lightEffectMode`) reports the current mode, which the on-mouse "Lighting toggle" (`[96,4,0]`)
can change.

Example Steady, brightness 4 (seq 2):
```
06 02 01 3A FF 03 40 00 FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF FF
```

---

## 7. Device status (read-only)

`receiveFeatureReport(5)` is called on connect and as a health check. Its return value is only
logged. The data arrives as **input report 4**. Chrome strips the report ID, so offsets are data
bytes:

```js
case 4: o.linkStatus=q.getUint8(0),o.currentLevel=q.getUint8(1),o.currentReportRate=q.getUint8(2),o.batteryLevel=q.getUint8(3),
        o.batteryStatus=q.getUint8(4),o.lightEffectMode=q.getUint8(5),o.maxReportRate=q.getUint8(7); ... o.sensorType=q.getUint8(8)
```

| Byte | Field | Notes |
|---|---|---|
| 0 | linkStatus | |
| 1 | currentLevel | 0-based DPI level |
| 2 | currentReportRate | codes from 5.1 |
| 3 | batteryLevel | % |
| 4 | batteryStatus | 1 charging, 2 full, else discharging |
| 5 | lightEffectMode | 0..7 |
| 6 | unused | |
| 7 | maxReportRate | |
| 8 | sensorType | |

The UI polls these fields every 100 ms. The mouse appears to send report 4 on its own when the
level, rate or mode changes on-device (**UNCERTAIN**).

---

## 8. Factory reset and reading configuration back

### Factory reset (cmd 15)

The UI path in device.js uses:
```js
const L=[15,t.getNextCommandSeq(),1];for(L.push(255);L.length<30;)L.push(255);
```
Wire: `0F seq 01 ck FF FF…FF`. Example (seq 3): `0F 03 01 FE FF FF …`.

app.js also exports an unused `reset` with 0x00 padding: `[15,a(),1]; B.push(255); …push(0)`.
After a reset the app also resets its localStorage profile to the template defaults. The reset
covers key mappings, DPI, and the other settings (per the i18n warning).

### Reading config back: not possible with this protocol

* The only reads are GET_FEATURE 6 (1-byte ack) and GET_FEATURE 5 → input report 4 (status:
  DPI level index, polling code, lighting mode, battery, sensor).
* There is **no command to read button mappings, macros, DPI values, colours, LOD, power or
  sensor settings.**
* The web app keeps all of these in **localStorage**:
  * `mouse-configs-<hostname>-<path>`: profiles with `keys`, `dpi`, `performance`, `other`.
  * `mouse-macros-…`: macro event lists.
* Multiple "profiles" exist only in the browser. The mouse holds one active config.
* On page load and on profile switch the app **pushes** its stored state to the mouse:
  * DPI + colours: `L()`→`ae()`.
  * Polling / LOD / power / sensor: `v()`.
  * Lighting: `S()`→`w()`.
  * All keys + erase/re-upload of all macros: `ge()`→`Xa()`, after 1 s.
* So the mouse's current button/macro configuration **cannot be read**. A helper must track what
  it wrote, or assume factory defaults after a cmd-15 reset.

---

## 9. Risky operations

Use an allowlist: only send opcodes 1–8, 15, 16, 17 with the layouts above.

**Firmware upgrade.** No upgrade or bootloader opcode exists in this app. The "program upgrade"
panel is disabled (`showUpgradePanel false`) and only links to `./mouse-upgrade.rar` /
`./receiver-upgrade.rar` downloads, which are external tools. Opcodes 0, 9, 10–14 and ≥18 are
unknown or unused on the wire. **Never send them**: one could be a DFU/bootloader entry,
flash-erase, or receiver pairing command.

| Opcode | Risk |
|---|---|
| 1 | Can leave the mouse with **no left click** (the app forbids this; enforce it yourself). Can disable buttons (`[96,0,0]`), or bind a macro button whose macro data is missing. Always send both packets (0x02 + 0x12) with all 10 buttons. |
| 17 | Erases **all** macros. Any button still bound to `0x90` then has no data until 16 succeeds. |
| 16 | A partial or failed chunk sequence leaves a corrupt macro. Wrong length bytes or more than 15 chunks are undefined. A "until any key" macro (mode 4) with movement or clicks can make the mouse hard to use until the button is remapped. |
| 2 | enableMask = 0, curLevel outside the mask, or a DPI above the sensor max / wrong step (50 vs 100) is untested firmware territory. Keep X and Y consistent. |
| 4 | A rate code above `maxReportRate` (e.g. 8 kHz codes over 2.4G/BT) is undefined. |
| 7 | sleepMin = 0 or > 15 is outside the UI range. |
| 15 | Factory reset wipes keys, DPI, lighting and settings. |
| All | Every write probably commits to flash, so debounce rapid changes. The app also retries ×3 with the same seq when the ack is not 1. Writes over the 2.4G receiver go through the receiver firmware; do not interleave commands without waiting for the ack. |
