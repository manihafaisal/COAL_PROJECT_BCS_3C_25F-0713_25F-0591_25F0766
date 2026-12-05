; ============================================================================
;  SUPER MARIO ENGINE   -   16-bit NASM .COM program for DOSBox 0.74
;  Build :  nasm -f bin mario.asm -o MARIO.COM
;  Only 8086 instructions are used (cpu 8086 makes NASM check this).
; ============================================================================
        cpu 8086
        bits 16
        org 0x100

        jmp main

; ----------------------------------------------------------------------------
;  CONSTANTS  (Module 1)
; ----------------------------------------------------------------------------
SCRW        equ 320
SCRH        equ 200
VIEWH       equ 192             ; 12 tile rows are shown, bottom 8 pixels stay black
TILE        equ 16
MAPW        equ 60
MAPH        equ 12
MAPSIZE     equ 720
WORLDW      equ 960
MAXCAM      equ 640
FEET0       equ 160             ; feet y of Mario standing on the ground (row 9)
START_X     equ 32
POLE_COL    equ 57

; colours (palette indexes, see "palette" in the data)
C_BLACK     equ 0
C_SKY       equ 1
C_WHITE     equ 3
C_RED       equ 4
C_GOLD      equ 16
C_NAVY      equ 19
C_HUDLBL    equ 20
C_TITLE     equ 21
C_LGREEN    equ 23
C_GREY      equ 26

; scan codes
SC_ESC      equ 0x01
SC_ENTER    equ 0x1C
SC_LSHIFT   equ 0x2A
SC_P        equ 0x19
SC_SPACE    equ 0x39
SC_UP       equ 0x48
SC_LEFT     equ 0x4B
SC_RIGHT    equ 0x4D
SC_DOWN     equ 0x50

; game states (index into state_table)
ST_TITLE    equ 0
ST_PLAYING  equ 1
ST_PAUSED   equ 2
ST_DYING    equ 3
ST_LIFELOST equ 4
ST_WIN      equ 5
ST_LEVELEND equ 6
ST_GAMEOVER equ 7
ST_EXIT     equ 8

; tile codes
T_SKY       equ 0
T_GROUND    equ 1
T_BRICK     equ 2
T_QCOIN     equ 3
T_QMUSH     equ 4
T_EMPTY     equ 5
T_COIN      equ 11
T_POLE      equ 12

; physics (Appendix A.5 scaled for the native 18.2 Hz timer: speed x1.65, accel x2.7)
ACCEL       equ 0x0057
BRAKE       equ 0x00AE
FRICTION    equ 0x002B
WALKMAX     equ 0x027C
RUNMAX      equ 0x0420
GRAVITY     equ 0x00AE
JUMPV       equ 0xF680          ; -9.5 px/frame
CUTOFF      equ 0xFCB3          ; -3.3
MAXFALL     equ 0x0680
BOUNCE      equ 0xFB0D          ; -4.95
BOUNCEHI    equ 0xF894          ; -7.4  (jump key held)
DEATHHOP    equ 0xF7E6          ; about 48 px up
GOOMBA_SPD  equ 0x00D4
KOOPA_SPD   equ 0x013C
SHELL_SPD   equ 0x04F3
MUSH_SPD    equ 0x01A6

; limits
MAXENT      equ 12
RECSIZE     equ 16
TICKS_SEC   equ 18
INVUL_TIME  equ 36
GRACE_TIME  equ 8
FLAT_TIME   equ 18

; enemy record fields
E_TYPE      equ 0               ; 0 free, 1 goomba, 2 koopa, 3 mushroom
E_STATE     equ 1               ; 0 waiting, 1 walking, 2 flat, 3 shell still, 4 shell sliding
E_X         equ 2               ; word, pixels
E_XF        equ 4               ; byte, fraction
E_DIR       equ 5               ; 0 right, 1 left
E_Y         equ 6               ; word, feet y
E_TIMER     equ 8
E_GRACE     equ 9

; push an immediate (8086 has no PUSH imm) - uses AX as scratch
%macro PUSHI 1
        mov ax,%1
        push ax
%endmacro

; ----------------------------------------------------------------------------
;  PROGRAM START  (Module 1, 2, 7, 8)
; ----------------------------------------------------------------------------
main:
        cld
        mov ax,cs               ; frame buffer lives in the free memory above the
        add ax,0x1000           ; program: segment CS+1000h (64000 bytes)
        mov [fbseg],ax
        mov es,ax
        xor di,di
        xor ax,ax
        mov cx,32000
        rep stosw               ; start with a black frame buffer
        push cs
        pop es

        mov ax,0x3509           ; save the old keyboard and timer vectors
        int 0x21
        mov [old09],bx
        mov [old09+2],es
        mov ax,0x3508
        int 0x21
        mov [old08],bx
        mov [old08+2],es
        push cs
        pop es

        mov ax,0x0013           ; VGA mode 13h
        int 0x10
        mov ax,0x1012           ; load our own palette (128 colours)
        xor bx,bx
        mov cx,128
        mov dx,palette
        int 0x10

        mov ax,0x2509           ; install our keyboard handler
        mov dx,kb_isr
        int 0x21
        mov ax,0x2508           ; install our timer handler
        mov dx,timer_isr
        int 0x21

        mov byte [state],ST_TITLE
        mov byte [needdraw],1
        mov byte [menusel],0
        mov ax,[ticks]
        mov [frame_tick],ax

; ---- main loop: one pass = one timer tick = one frame ----------------------
mainloop:
        mov ax,[ticks]          ; wait for the next timer tick
        cmp ax,[frame_tick]
        je mainloop
        mov [frame_tick],ax
        mov bl,[state]
        cmp bl,ST_EXIT
        je quit
        xor bh,bh
        shl bx,1
        call [state_table+bx]   ; jump table: run the handler of the current state
        jmp mainloop

; ---- clean exit: restore both vectors and the text mode ---------------------
quit:
        push ds
        mov ax,0x2509
        lds dx,[old09]
        int 0x21
        pop ds
        push ds
        mov ax,0x2508
        lds dx,[old08]
        int 0x21
        pop ds
        mov ax,0x0003
        int 0x10
        mov ax,0x4C00
        int 0x21

; ----------------------------------------------------------------------------
;  INTERRUPT HANDLERS  (Modules 7, 8)
; ----------------------------------------------------------------------------
; Name: timer_isr
; Purpose: Count timer interrupts used by the game loop.
; Inputs: Timer interrupt entry. CS is used to access game data.
; Outputs: Increments the word at [CS:ticks].
; Control passes to the original handler at [CS:old08].
; Registers changed: No general-purpose registers before chaining.
; INC changes arithmetic flags except CF.
timer_isr:
        inc word [cs:ticks]
        jmp far [cs:old08]

; Name: kb_isr
; Purpose: Track held keys and new key presses for INT 09h.
; Inputs: Scan-code byte from keyboard port 60h.
; Outputs: Updates keys and keyhit, then sends EOI to port 20h.
; Prefix bytes E0h and E1h are ignored.
; Registers changed: AX, BX and DS are restored.
; IRET restores the interrupted program's flags.
kb_isr:
        push ax
        push bx
        push ds
        push cs
        pop ds
        in al,0x60
        cmp al,0xE0             ; extended-key prefix: ignore
        je .eoi
        cmp al,0xE1
        je .eoi
        mov bl,al
        and bl,0x7F
        xor bh,bh
        test al,0x80
        jnz .release
        cmp byte [keys+bx],0
        jne .down
        mov byte [keyhit+bx],1  ; new press (not auto-repeat)
.down:  mov byte [keys+bx],1
        jmp .eoi
.release:
        mov byte [keys+bx],0
.eoi:   mov al,0x20             ; end of interrupt
        out 0x20,al
        pop ds
        pop bx
        pop ax
        iret

; GetHit(scancode)  -> AL = 1 if the key was pressed since the last call (clears it)
GetHit:
        push bp
        mov bp,sp
        push bx
        mov bx,[bp+4]
        xor ax,ax
        cmp byte [keyhit+bx],0
        je .no
        mov byte [keyhit+bx],0
        mov al,1
.no:    pop bx
        pop bp
        ret 2

; ClearKeys: forget every pending key press
ClearKeys:
        push ax
        push cx
        push di
        push es
        push cs
        pop es
        mov di,keyhit
        xor ax,ax
        mov cx,64
        rep stosw
        pop es
        pop di
        pop cx
        pop ax
        ret

; ----------------------------------------------------------------------------
;  DRAWING PRIMITIVES  (Modules 2, 3, 4, 5)   all draw into the frame buffer
; ----------------------------------------------------------------------------
; Name: PutPixel
; Purpose: Draw one pixel in the off-screen frame buffer.
; Inputs: [BP+8] = x, [BP+6] = y, [BP+4] = colour.
; Outputs: One pixel written to the frame buffer. No return value.
; Registers changed: SP advances past the three arguments.
; Preserves AX, BX, CX, DI, ES, and BP. Flags may change.
PutPixel:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push di
        push es
        mov es,[fbseg]
        mov ax,[bp+6]
        mov cl,6
        shl ax,cl               ; y*64
        mov bx,ax
        shl ax,1
        shl ax,1                ; y*256
        add ax,bx               ; y*320
        add ax,[bp+8]
        mov di,ax
        mov al,[bp+4]
        mov [es:di],al
        pop es
        pop di
        pop cx
        pop bx
        pop ax
        pop bp
        ret 6

; FillRect(x, y, w, h, colour)
FillRect:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push dx
        push di
        push es
        mov es,[fbseg]
        mov ax,[bp+10]
        mov cl,6
        shl ax,cl
        mov bx,ax
        shl ax,1
        shl ax,1
        add ax,bx
        add ax,[bp+12]
        mov di,ax
        mov dx,[bp+6]
        mov al,[bp+4]
.row:   mov cx,[bp+8]
        push di
        rep stosb
        pop di
        add di,SCRW
        dec dx
        jnz .row
        pop es
        pop di
        pop dx
        pop cx
        pop bx
        pop ax
        pop bp
        ret 10

; Name: ClearFrame
; Purpose: Fill rows 16 through 191 of the off-screen frame buffer.
; Inputs: Low byte of [BP+4] = colour, [fbseg] = buffer segment.
; Requires DF = 0 so REP STOSW writes forward.
; Outputs: Fills 28160 words starting at byte offset 5120.
; Registers changed: AX, CX, DI, ES and BP are restored.
; RET 2 removes the colour argument.
ClearFrame:
        push bp
        mov bp,sp
        push ax
        push cx
        push di
        push es
        mov es,[fbseg]
        mov al,[bp+4]
        mov ah,al
        mov di,5120             ; the HUD strip (16 rows) is drawn over anyway
        mov cx,28160
        rep stosw
        pop es
        pop di
        pop cx
        pop ax
        pop bp
        ret 2

; CopyFrame: frame buffer -> video memory A000h (REP MOVSW)
CopyFrame:
        push ax
        push cx
        push si
        push di
        push ds
        push es
        mov ax,0xA000
        mov es,ax
        mov ax,[fbseg]
        mov ds,ax
        xor si,si
        xor di,di
        mov cx,30720
        rep movsw
        pop es
        pop ds
        pop di
        pop si
        pop cx
        pop ax
        ret

; DrawTile(sprite, sx, sy): opaque 16x16 block, clipped left and right
DrawTile:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push es
        mov es,[fbseg]
        mov si,[bp+8]
        mov dx,[bp+6]           ; first column on screen
        mov ax,[bp+4]           ; sy
        mov cl,6
        shl ax,cl               ; sy*64
        mov di,ax
        shl di,1
        shl di,1                ; sy*256
        add di,ax               ; sy*320
        cmp dx,0
        jl .clip
        cmp dx,SCRW-16
        jg .clip
        add di,dx               ; fast path: the whole tile is on screen
        mov ax,16
.f:     mov cx,8
        rep movsw
        add di,SCRW-16
        dec ax
        jnz .f
        jmp .out
.clip:  xor bx,bx               ; pixels cut off on the left
        cmp dx,0
        jge .l1
        mov bx,dx
        neg bx
        xor dx,dx
.l1:    mov cx,[bp+6]
        add cx,16
        cmp cx,SCRW
        jle .l2
        mov cx,SCRW
.l2:    sub cx,dx               ; cx = pixels to copy per row
        jle .out
        add si,bx
        add di,dx
        mov bx,16
        sub bx,cx               ; source step after a row
        mov dx,SCRW
        sub dx,cx               ; destination step after a row
        mov ax,16
.r:     push cx
        rep movsb
        pop cx
        add si,bx
        add di,dx
        dec ax
        jnz .r
.out:   pop es
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        pop bp
        ret 6

; Name: DrawSprite
; Purpose: Draw a sprite into the frame buffer, clipping at screen edges.
; Inputs: [BP+14] = sprite address, [BP+12] = x, [BP+10] = y,
; [BP+8] = width, [BP+6] = height, [BP+4] = flags.
; Outputs: Writes visible pixels. Colour 0 is transparent.
; Flag bit 0 selects horizontal mirroring.
; Registers changed: Working registers are restored.
; RET 12 removes the six arguments. Arithmetic flags may change.
DrawSprite:
        push bp
        mov bp,sp
        sub sp,10               ; [bp-2] rows left  [bp-4] y  [bp-6] row start
        push ax                 ; [bp-8] start offset in a row  [bp-10] step
        push bx
        push cx
        push dx
        push si
        push di
        push es
        mov es,[fbseg]
        mov ax,[bp+14]
        mov [bp-6],ax
        mov ax,[bp+6]
        mov [bp-2],ax
        mov ax,[bp+10]
        mov [bp-4],ax
        mov word [bp-8],0
        mov word [bp-10],1
        test word [bp+4],1
        jz .nm
        mov ax,[bp+8]
        dec ax
        mov [bp-8],ax           ; mirrored: read every row from its last pixel
        mov word [bp-10],-1
.nm:    mov ax,[bp+12]
        cmp ax,0
        jl .slow
        add ax,[bp+8]
        cmp ax,SCRW
        jg .slow
        mov ax,[bp+10]
        cmp ax,0
        jl .slow
        add ax,[bp+6]
        cmp ax,VIEWH
        jg .slow
        mov ax,[bp+10]          ; ---- fast path
        mov cl,6
        shl ax,cl
        mov di,ax
        shl ax,1
        shl ax,1
        add di,ax
        add di,[bp+12]          ; di = y*320 + x
        mov bx,[bp-10]
.frow:  mov si,[bp-6]
        add si,[bp-8]
        mov cx,[bp+8]
.fpx:   mov al,[si]
        add si,bx
        or al,al
        jz .ftr
        mov [es:di],al
.ftr:   inc di
        loop .fpx
        add di,SCRW
        sub di,[bp+8]
        mov ax,[bp-6]
        add ax,[bp+8]
        mov [bp-6],ax
        dec word [bp-2]
        jnz .frow
        jmp .out
.slow:  mov bx,[bp-10]          ; ---- slow path: clip every pixel
.row:   mov si,[bp-6]
        add si,[bp-8]
        mov ax,[bp-4]
        cmp ax,VIEWH
        jae .skip               ; unsigned: also catches y < 0
        mov cl,6
        shl ax,cl
        mov di,ax
        shl ax,1
        shl ax,1
        add di,ax               ; di = y*320
        mov cx,[bp+8]
        mov dx,[bp+12]
.px:    mov al,[si]
        add si,bx
        or al,al
        jz .next
        cmp dx,SCRW
        jae .next
        push di
        add di,dx
        mov [es:di],al
        pop di
.next:  inc dx
        loop .px
.skip:  mov ax,[bp-6]
        add ax,[bp+8]
        mov [bp-6],ax
        inc word [bp-4]
        dec word [bp-2]
        jnz .row
.out:   pop es
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        mov sp,bp
        pop bp
        ret 12

; DrawSpans(data, x, y, rows): sprite stored as runs, one REP MOVSB per run (clouds, bushes, castle)
;   row = number of runs, then per run: x offset, length, pixels
DrawSpans:
        push bp
        mov bp,sp
        sub sp,4                ; [bp-2] y  [bp-4] rows left
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push es
        mov es,[fbseg]
        mov si,[bp+10]
        mov ax,[bp+6]
        mov [bp-2],ax
        mov ax,[bp+4]
        mov [bp-4],ax
.row:   xor ah,ah
        mov al,[si]
        inc si
        mov dx,ax               ; runs in this row
        mov ax,[bp-2]
        cmp ax,VIEWH
        jae .skiprow
        mov cl,6
        shl ax,cl
        mov bx,ax
        shl ax,1
        shl ax,1
        add bx,ax               ; bx = y*320
.run:   or dx,dx
        jz .rowend
        xor ah,ah
        mov al,[si]
        mov cx,[bp+8]
        add cx,ax               ; cx = x of the run on screen
        mov al,[si+1]           ; ax = length
        add si,2
        mov di,si
        add di,ax
        push di                 ; where the next run starts
        cmp cx,0
        jge .noleft
        sub si,cx               ; cut the part left of the screen
        add ax,cx
        xor cx,cx
.noleft:
        mov di,cx
        add di,ax
        cmp di,SCRW
        jle .noright
        sub di,SCRW
        sub ax,di               ; cut the part right of the screen
.noright:
        cmp ax,0
        jle .nodraw
        mov di,bx
        add di,cx
        mov cx,ax
        rep movsb
.nodraw:
        pop si
        dec dx
        jmp .run
.skiprow:
        or dx,dx
        jz .rowend
        xor ah,ah
        mov al,[si+1]
        add si,ax
        add si,2
        dec dx
        jmp .skiprow
.rowend:
        inc word [bp-2]
        dec word [bp-4]
        jnz .row
        pop es
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        mov sp,bp
        pop bp
        ret 8

; DrawGlyph(glyph_ptr, x, y, colour, scale): one 8x8 character
DrawGlyph:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        push es
        mov es,[fbseg]
        mov si,[bp+12]
        cmp word [bp+4],1
        jne .slow
        mov ax,[bp+8]           ; fast path, scale 1: write the pixels directly
        mov cl,6
        shl ax,cl
        mov di,ax
        shl di,1
        shl di,1
        add di,ax
        add di,[bp+10]
        mov dl,[bp+6]
        mov bx,8
.frow:  mov al,[si]
        inc si
        mov cx,8
.fcol:  shl al,1
        jnc .fskip
        mov [es:di],dl
.fskip: inc di
        loop .fcol
        add di,312
        dec bx
        jnz .frow
        jmp .out
.slow:  xor bx,bx               ; slow path: one FillRect per lit pixel
.srow:  mov al,[si]
        inc si
        mov cx,8
        xor dx,dx
.scol:  shl al,1
        jnc .snext
        push ax
        push bx
        push cx
        push dx
        mov ax,dx
        mul word [bp+4]
        add ax,[bp+10]
        push ax                 ; x
        mov ax,bx
        mul word [bp+4]
        add ax,[bp+8]
        push ax                 ; y
        push word [bp+4]        ; w
        push word [bp+4]        ; h
        push word [bp+6]        ; colour
        call FillRect
        pop dx
        pop cx
        pop bx
        pop ax
.snext: inc dx
        loop .scol
        inc bx
        cmp bx,8
        jb .srow
.out:   pop es
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        pop bp
        ret 10

; DrawText(x, y, string, colour, scale, pitch): zero-terminated, font starts at ASCII 32
DrawText:
        push bp
        mov bp,sp
        push ax
        push bx
        push si
        mov si,[bp+10]          ; the running x is kept in [bp+14]
.ch:    mov bl,[si]
        inc si
        or bl,bl
        jz .done
        xor bh,bh
        sub bx,32
        mov cl,3
        shl bx,cl
        add bx,font
        push bx                 ; glyph
        push word [bp+14]       ; x
        push word [bp+12]       ; y
        push word [bp+8]        ; colour
        push word [bp+6]        ; scale
        call DrawGlyph
        mov ax,[bp+4]
        add [bp+14],ax
        jmp .ch
.done:  pop si
        pop bx
        pop ax
        pop bp
        ret 12

; FormatNum(buffer, digits, low, high): 32-bit number -> zero padded decimal text
;   repeated DIV 10 (high word first, then low word with the remainder)
FormatNum:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push dx
        push di
        mov di,[bp+10]
        add di,[bp+8]
        mov byte [di],0
        mov bx,[bp+8]
        mov cx,10
.dig:   mov ax,[bp+4]           ; high word
        xor dx,dx
        div cx
        mov [bp+4],ax
        mov ax,[bp+6]           ; low word (remainder is already in DX)
        div cx
        mov [bp+6],ax
        add dl,'0'
        dec di
        mov [di],dl
        dec bx
        jnz .dig
        pop di
        pop dx
        pop cx
        pop bx
        pop ax
        pop bp
        ret 8

; Name: GetTile
; Purpose: Look up a tile in the working level map.
; Inputs: [BP+6] = world x, [BP+4] = world y.
; Outputs: AX = tile code. Left/right outside the map returns 1.
; If x is in range, above/below the map returns 0.
; Registers changed: AX. BX, CX, DX and BP are restored.
; RET 4 removes the two arguments. Arithmetic flags may change.
GetTile:
        push bp
        mov bp,sp
        push bx
        push cx
        push dx
        mov ax,[bp+6]
        cmp ax,0
        jl .wall
        cmp ax,WORLDW
        jge .wall
        mov bx,[bp+4]
        cmp bx,0
        jl .air
        cmp bx,VIEWH
        jge .air
        mov cl,4
        shr ax,cl               ; column
        shr bx,cl               ; row
        mov dx,bx
        mov cl,6
        shl bx,cl
        shl dx,1
        shl dx,1
        sub bx,dx               ; row*64 - row*4 = row*60
        add bx,ax
        mov al,[map_work+bx]
        xor ah,ah
        jmp .out
.wall:  mov ax,1
        jmp .out
.air:   xor ax,ax
.out:   pop dx
        pop cx
        pop bx
        pop bp
        ret 4

; SolidAt(px, py) -> AX = 1 if the tile is solid (codes 1..10)
SolidAt:
        push bp
        mov bp,sp
        push word [bp+6]
        push word [bp+4]
        call GetTile
        cmp ax,1
        jb .no
        cmp ax,10
        ja .no
        mov ax,1
        jmp .out
.no:    xor ax,ax
.out:   pop bp
        ret 4

; TilePtr(col, row) -> AX = address of that tile in the working map
TilePtr:
        push bp
        mov bp,sp
        push bx
        push cx
        mov ax,[bp+4]
        mov bx,ax
        mov cl,6
        shl ax,cl
        shl bx,1
        shl bx,1
        sub ax,bx
        add ax,[bp+6]
        add ax,map_work
        pop cx
        pop bx
        pop bp
        ret 4

; ----------------------------------------------------------------------------
;  DRAWING THE WORLD  (Modules 3, 4, 5, 6)
; ----------------------------------------------------------------------------
; DrawOneTile(code, sx, sy)
DrawOneTile:
        push bp
        mov bp,sp
        push ax
        push bx
        mov bx,[bp+8]
        cmp bx,T_COIN
        jne .notcoin
        PUSHI spr_coin
        push word [bp+6]
        push word [bp+4]
        PUSHI 16
        PUSHI 16
        PUSHI 0
        call DrawSprite
        jmp .out
.notcoin:
        cmp bx,T_POLE
        jne .normal
        cmp word [bp+4],32      ; the top of the pole (row 2) has the ball
        jne .normal
        PUSHI spr_t_poletop
        push word [bp+6]
        push word [bp+4]
        call DrawTile
        jmp .out
.normal:
        shl bx,1
        push word [tile_spr+bx]
        push word [bp+6]
        push word [bp+4]
        call DrawTile
.out:   pop bx
        pop ax
        pop bp
        ret 6

; DrawMap: draw the 21 visible columns, starting at column camx>>4 and
;          shifted left by camx&15 pixels so the picture scrolls pixel by pixel
DrawMap:
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        mov ax,[camx]
        mov cl,4
        shr ax,cl
        mov [dm_first],ax
        mov bx,MAPW
        sub bx,ax
        cmp bx,21
        jle .n
        mov bx,21
.n:     mov [dm_n],bx           ; number of columns that exist
        mov ax,[camx]
        and ax,15
        mov [dm_off],ax
        mov si,1                ; row 0 is the HUD strip
.row:   push word [dm_first]
        push si
        call TilePtr
        mov bx,ax               ; bx walks along the tiles of this row
        xor di,di
.col:   mov al,[bx]
        or al,al
        jz .nc
        xor ah,ah
        push ax                 ; code
        mov dx,di
        mov cl,4
        shl dx,cl
        sub dx,[dm_off]
        push dx                 ; sx
        mov dx,si
        shl dx,cl
        push dx                 ; sy
        call DrawOneTile
.nc:    inc bx
        inc di
        cmp di,[dm_n]
        jb .col
        inc si
        cmp si,MAPH
        jb .row
        pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; DrawDecor: clouds, bushes and the castle (table of sprite, world x, y, w, h)
DrawDecor:
        push ax
        push bx
        push cx
        push dx
        push si
        mov si,decor_tab
        mov cx,decor_count
.next:  mov ax,[si+2]
        sub ax,[camx]           ; screen x
        mov dx,[si+6]
        neg dx
        cmp ax,dx
        jle .skip               ; completely left of the screen
        cmp ax,SCRW
        jge .skip
        push cx
        push word [si]
        push ax
        push word [si+4]
        push word [si+8]
        call DrawSpans
        pop cx
.skip:  add si,10
        loop .next
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; DrawEntities: enemies, shells, mushrooms (indexed addressing on the record table),
;               the popping coin and the flag cloth
DrawEntities:
        push ax
        push bx
        push cx
        push dx
        push si
        mov si,enemies
        mov cx,MAXENT
.next:  mov al,[si+E_TYPE]
        or al,al
        jz .skip
        mov dx,0                ; flags
        cmp al,3
        je .mush
        cmp al,2
        je .koopa
        mov bx,spr_goomba       ; goomba
        cmp byte [si+E_STATE],2
        jne .gwalk
        mov bx,spr_goomba_flat
        jmp .draw
.gwalk: mov ax,[ticks]
        push cx
        mov cl,3
        shr ax,cl               ; swap feet every 8 ticks
        pop cx
        and ax,1
        mov dx,ax
        jmp .draw
.koopa: cmp byte [si+E_STATE],3
        jae .shell
        mov bx,spr_koopa        ; the picture looks left, mirror it when walking right
        cmp byte [si+E_DIR],0
        jne .draw
        mov dx,1
        jmp .draw
.shell: mov bx,spr_shell
        jmp .draw
.mush:  mov bx,spr_mushroom
.draw:  push cx
        push bx
        mov ax,[si+E_X]
        sub ax,[camx]
        push ax
        mov ax,[si+E_Y]
        sub ax,16
        push ax
        PUSHI 16
        PUSHI 16
        push dx
        call DrawSprite
        pop cx
.skip:  add si,RECSIZE
        loop .next
        ; the coin that pops out of a "?" block
        cmp byte [popt],0
        je .nopop
        PUSHI spr_coin
        mov ax,[popx]
        sub ax,[camx]
        push ax
        mov al,12
        sub al,[popt]
        mov ah,3
        mul ah
        mov bx,ax
        mov ax,[popy]
        sub ax,16
        sub ax,bx
        push ax
        PUSHI 16
        PUSHI 16
        PUSHI 0
        call DrawSprite
.nopop:
        ; the flag cloth beside the pole
        PUSHI spr_cloth
        mov ax,POLE_COL*16-5
        sub ax,[camx]
        push ax
        push word [flagy]
        PUSHI 8
        PUSHI 8
        PUSHI 0
        call DrawSprite
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; DrawMario: pose and size depend on health, speed and ground contact
DrawMario:
        push ax
        push bx
        push cx
        push dx
        cmp byte [mvis],0
        jne .jump_fix_1108 ; 8086: skip long jump when condition is false
        jmp near .out
.jump_fix_1108:
        mov ax,[minvul]
        or ax,ax
        jz .show
        test al,1
        jnz .out                ; blink: draw only every second frame
.show:  mov dx,[mface]
        and dx,1                ; mirror when facing left
        mov bx,spr_sm_stand
        mov cx,16               ; height
        cmp byte [state],ST_DYING
        je .small_jump
        cmp word [mh],32
        je .super
        cmp byte [mground],0
        je .small_jump
        cmp word [mvx],0
        je .small_draw
        mov ax,[ticks]
        test al,2
        jz .small_draw
        mov bx,spr_sm_run
        jmp .small_draw
.small_jump:
        mov bx,spr_sm_jump
.small_draw:
        jmp .draw
.super: mov cx,32
        mov bx,spr_sp_stand
        cmp byte [mground],0
        je .sjump
        cmp word [mvx],0
        je .draw
        mov ax,[ticks]
        test al,2
        jz .draw
        mov bx,spr_sp_run
        jmp .draw
.sjump: mov bx,spr_sp_jump
.draw:  push bx
        mov ax,[mx]
        sub ax,[camx]
        push ax
        mov ax,[my]
        sub ax,cx
        push ax
        PUSHI 16
        push cx
        push dx
        call DrawSprite
.out:   pop dx
        pop cx
        pop bx
        pop ax
        ret

; StripZeros(ptr) -> AX = ptr moved over leading '0' characters (keeps the last digit)
StripZeros:
        push bp
        mov bp,sp
        push bx
        mov bx,[bp+4]
.l:     cmp byte [bx],'0'
        jne .done
        cmp byte [bx+1],0
        je .done
        inc bx
        jmp .l
.done:  mov ax,bx
        pop bx
        pop bp
        ret 2

; SpaceZeros(ptr): replace leading '0' characters by blanks (keeps the last digit)
SpaceZeros:
        push bp
        mov bp,sp
        push bx
        mov bx,[bp+4]
.l:     cmp byte [bx],'0'
        jne .done
        cmp byte [bx+1],0
        je .done
        mov byte [bx],' '
        inc bx
        jmp .l
.done:  pop bx
        pop bp
        ret 2

; DrawHud: black strip with SCORE, COINS, WORLD, TIME, LIVES and hearts
DrawHud:
        push ax
        push bx
        push cx
        push si
        push di
        mov ax,[score]          ; unchanged since the last frame? just copy the saved strip
        cmp ax,[hs_score]
        jne .redraw
        mov ax,[score+2]
        cmp ax,[hs_score+2]
        jne .redraw
        mov ax,[timeleft]
        cmp ax,[hs_time]
        jne .redraw
        mov al,[coins]
        cmp al,[hs_coins]
        jne .redraw
        mov al,[lives]
        cmp al,[hs_lives]
        jne .redraw
        mov al,[mhp]
        cmp al,[hs_hp]
        jne .redraw
        push es
        mov es,[fbseg]
        mov si,hudbuf
        xor di,di
        mov cx,2560
        rep movsw
        pop es
        jmp .done
.redraw:
        mov ax,[score]
        mov [hs_score],ax
        mov ax,[score+2]
        mov [hs_score+2],ax
        mov ax,[timeleft]
        mov [hs_time],ax
        mov al,[coins]
        mov [hs_coins],al
        mov al,[lives]
        mov [hs_lives],al
        mov al,[mhp]
        mov [hs_hp],al
        PUSHI 0
        PUSHI 0
        PUSHI 320
        PUSHI 16
        PUSHI C_BLACK
        call FillRect
        ; labels (gold)
        PUSHI 7
        PUSHI 0
        PUSHI txt_score
        PUSHI C_HUDLBL
        PUSHI 1
        PUSHI 6
        call DrawText
        PUSHI 63
        PUSHI 0
        PUSHI txt_coins
        PUSHI C_HUDLBL
        PUSHI 1
        PUSHI 6
        call DrawText
        PUSHI 108
        PUSHI 0
        PUSHI txt_world
        PUSHI C_HUDLBL
        PUSHI 1
        PUSHI 6
        call DrawText
        PUSHI 156
        PUSHI 0
        PUSHI txt_time
        PUSHI C_HUDLBL
        PUSHI 1
        PUSHI 6
        call DrawText
        PUSHI 204
        PUSHI 0
        PUSHI txt_lives
        PUSHI C_HUDLBL
        PUSHI 1
        PUSHI 6
        call DrawText
        PUSHI 252
        PUSHI 0
        PUSHI txt_health
        PUSHI C_HUDLBL
        PUSHI 1
        PUSHI 6
        call DrawText
        ; score: 6 digits
        PUSHI numbuf
        PUSHI 6
        push word [score]
        push word [score+2]
        call FormatNum
        PUSHI 7
        PUSHI 8
        PUSHI numbuf
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 6
        call DrawText
        ; coins: x + 2 digits
        mov byte [numbuf],'x'
        mov ax,numbuf+1
        push ax
        PUSHI 2
        xor ah,ah
        mov al,[coins]
        push ax
        PUSHI 0
        call FormatNum
        PUSHI 63
        PUSHI 8
        PUSHI numbuf
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 6
        call DrawText
        ; world
        PUSHI 108
        PUSHI 8
        PUSHI txt_w11
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 6
        call DrawText
        ; time: 3 digits
        PUSHI numbuf
        PUSHI 3
        push word [timeleft]
        PUSHI 0
        call FormatNum
        PUSHI 156
        PUSHI 8
        PUSHI numbuf
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 6
        call DrawText
        ; lives: x + number without leading zero
        mov byte [numbuf],'x'
        mov ax,numbuf+1
        push ax
        PUSHI 2
        xor ah,ah
        mov al,[lives]
        push ax
        PUSHI 0
        call FormatNum
        mov ax,numbuf+1
        push ax
        call StripZeros
        dec ax
        mov bx,ax
        mov byte [bx],'x'
        PUSHI 204
        PUSHI 8
        push bx
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 6
        call DrawText
        ; hearts: first always filled, second filled only for Super Mario
        PUSHI spr_heart_f
        PUSHI 252
        PUSHI 8
        PUSHI 8
        PUSHI 8
        PUSHI 0
        call DrawSprite
        mov bx,spr_heart_e
        cmp byte [mhp],2
        jne .h2
        mov bx,spr_heart_f
.h2:    push bx
        PUSHI 262
        PUSHI 8
        PUSHI 8
        PUSHI 8
        PUSHI 0
        call DrawSprite
        push ds                 ; remember the finished strip
        push es
        push cs
        pop es
        mov ax,[fbseg]
        mov ds,ax
        xor si,si
        mov di,hudbuf
        mov cx,2560
        rep movsw
        pop es
        pop ds
.done:  pop di
        pop si
        pop cx
        pop bx
        pop ax
        ret

; DrawScene: one complete picture of the playing field (steps 9 of the frame order)
DrawScene:
        PUSHI C_SKY
        call ClearFrame
        call DrawDecor
        call DrawMap
        call DrawEntities
        call DrawMario
        call DrawHud
        ret

; ----------------------------------------------------------------------------
;  SCORE, COINS, LIVES  (Module 13)
; ----------------------------------------------------------------------------
; AddScore(points): 32-bit score with ADD / ADC, clamped to 999999
; Name: AddScore
; Purpose: Add points to the 32-bit score and cap it at 999999.
; Inputs: [BP+4] = unsigned points to add.
; Outputs: Updates [score] and [score+2], the low and high words.
; Registers changed: AX and BP are restored.
; RET 2 removes the points argument. Arithmetic flags may change.
AddScore:
        push bp
        mov bp,sp
        push ax
        mov ax,[bp+4]
        add [score],ax
        adc word [score+2],0
        cmp word [score+2],0x0F
        jb .ok
        ja .clamp
        cmp word [score],0x423F
        jbe .ok
.clamp: mov word [score+2],0x0F
        mov word [score],0x423F
.ok:    pop ax
        pop bp
        ret 2

; AddLife: lives + 1 (never above 99)
AddLife:
        cmp byte [lives],99
        jae .no
        inc byte [lives]
.no:    ret

; AddCoin: coins + 1, every 100 coins give a life and the counter restarts
AddCoin:
        inc byte [coins]
        cmp byte [coins],100
        jb .no
        mov byte [coins],0
        call AddLife
.no:    ret

; ----------------------------------------------------------------------------
;  HURT, DIE, WIN  (Modules 12, 14)
; ----------------------------------------------------------------------------
; Die(kind): kind 0 = hop up and fall, kind 1 = pit (just keep falling)
Die:
        push bp
        mov bp,sp
        mov byte [state],ST_DYING
        mov word [stimer],0
        mov word [mvx],0
        mov word [minvul],0
        mov byte [mground],0
        cmp word [bp+4],0
        jne .pit
        mov word [mvy],DEATHHOP
.pit:   pop bp
        ret 2

; Hurt: an enemy touched Mario (no effect while he is blinking)
Hurt:
        cmp word [minvul],0
        jne .out
        cmp byte [mhp],2
        je .shrink
        PUSHI 0
        call Die
        ret
.shrink:
        mov byte [mhp],1        ; Super -> Small, feet stay where they are
        mov word [mh],16
        mov word [minvul],INVUL_TIME
.out:   ret

; StartWin(row): Mario touched the pole, row = map row of his feet
StartWin:
        push bp
        mov bp,sp
        push ax
        push bx
        mov ax,[bp+4]
        mov bx,5000
        cmp ax,3
        jbe .add
        mov bx,2000
        cmp ax,4
        je .add
        mov bx,800
        cmp ax,5
        je .add
        mov bx,400
        cmp ax,7
        jbe .add
        mov bx,100
.add:   push bx
        call AddScore
        mov byte [state],ST_WIN
        mov byte [wphase],0
        mov word [mx],POLE_COL*16-7
        mov byte [mxf],0
        mov word [mvx],0
        mov word [mvy],0
        mov word [mface],0
        mov byte [mground],1
        pop bx
        pop ax
        pop bp
        ret 2

; ----------------------------------------------------------------------------
;  TILE COLLISION HELPERS  (Module 10)
; ----------------------------------------------------------------------------
; HitColumn(px) -> AX = 1 if any solid tile at world x = px along Mario's body
HitColumn:
        push bp
        mov bp,sp
        push bx
        push dx
        mov dx,[my]
        sub dx,[mh]             ; dx = top of Mario
        mov bx,[my]
        dec bx                  ; first sample: the lowest pixel row
.l:     push word [bp+4]
        push bx
        call SolidAt
        or ax,ax
        jnz .out
        cmp bx,dx
        jle .none
        sub bx,16
        cmp bx,dx
        jge .l
        mov bx,dx
        jmp .l
.none:  xor ax,ax
.out:   pop dx
        pop bx
        pop bp
        ret 2

; BlockHit(col, row): Mario's head hit this tile from below (section 5.9)
; Name: BlockHit
; Purpose: Handle a brick or question block hit from below.
; Inputs: [BP+6] = tile column, [BP+4] = tile row.
; Outputs: Can change the working tile, award points or a coin,
; or spawn a mushroom, depending on the block type.
; Registers changed: AX, BX, CX and BP are restored by this routine.
; RET 4 removes the two arguments. Arithmetic flags may change.
BlockHit:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push word [bp+6]
        push word [bp+4]
        call TilePtr
        mov bx,ax
        mov al,[bx]
        cmp al,T_BRICK
        jne .q
        cmp byte [mhp],2
        jne .out                ; Small Mario: the brick stays
        mov byte [bx],T_SKY
        PUSHI 50
        call AddScore
        jmp .out
.q:     cmp al,T_QCOIN
        jne .m
        mov byte [bx],T_EMPTY
        PUSHI 200
        call AddScore
        call AddCoin
        mov byte [popt],12
        mov cl,4
        mov ax,[bp+6]
        shl ax,cl
        mov [popx],ax
        mov ax,[bp+4]
        shl ax,cl
        mov [popy],ax
        jmp .out
.m:     cmp al,T_QMUSH
        jne .out
        mov byte [bx],T_EMPTY
        push word [bp+6]
        push word [bp+4]
        call SpawnMushroom
.out:   pop cx
        pop bx
        pop ax
        pop bp
        ret 4

; SpawnMushroom(col, row): a mushroom appears on top of the block
SpawnMushroom:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        mov bx,enemies
        mov cx,MAXENT
.f:     cmp byte [bx+E_TYPE],0
        je .found
        add bx,RECSIZE
        loop .f
        jmp .out
.found: mov byte [bx+E_TYPE],3
        mov byte [bx+E_STATE],1
        mov byte [bx+E_DIR],0
        mov byte [bx+E_XF],0
        mov cl,4
        mov ax,[bp+6]
        shl ax,cl
        mov [bx+E_X],ax
        mov ax,[bp+4]
        shl ax,cl
        mov [bx+E_Y],ax
.out:   pop cx
        pop bx
        pop ax
        pop bp
        ret 4

; ----------------------------------------------------------------------------
;  MARIO MOVEMENT AND PHYSICS  (Modules 9, 10)   8.8 fixed point
; ----------------------------------------------------------------------------
; Name: UpdateMario
; Purpose: Advance player movement and physics by one game tick.
; Inputs: Held-key table, player position, velocity and current map.
; Outputs: Updates player movement state and can trigger block hits or death.
; Position uses integer coordinates plus separate fractional bytes.
; Registers changed: AX, BX, CX and DX are restored.
; Arithmetic flags may change.
UpdateMario:
        push ax
        push bx
        push cx
        push dx
        ; ---- horizontal speed from the key-state table
        mov ax,[mvx]
        mov bx,WALKMAX
        cmp byte [keys+SC_LSHIFT],0
        je .hmax
        mov bx,RUNMAX
.hmax:  cmp byte [keys+SC_RIGHT],0
        je .noright
        cmp byte [keys+SC_LEFT],0
        jne .friction
        mov word [mface],0
        cmp ax,0
        jge .addr
        add ax,BRAKE            ; turning round brakes faster than friction
        jmp .store
.addr:  add ax,ACCEL
        cmp ax,bx
        jle .store
        mov ax,bx
        jmp .store
.noright:
        cmp byte [keys+SC_LEFT],0
        je .friction
        mov word [mface],1
        cmp ax,0
        jle .addl
        sub ax,BRAKE
        jmp .store
.addl:  sub ax,ACCEL
        neg bx
        cmp ax,bx
        jge .store
        mov ax,bx
        jmp .store
.friction:
        cmp ax,0
        je .store
        jl .fneg
        sub ax,FRICTION
        jge .store
        xor ax,ax
        jmp .store
.fneg:  add ax,FRICTION
        jle .store
        xor ax,ax
.store: mov [mvx],ax

        ; ---- move one axis at a time: x first
        mov bx,ax
        mov cl,8
        sar ax,cl               ; whole pixels (signed)
        add [mxf],bl            ; fraction, carry goes into the pixels
        adc ax,0
        add [mx],ax
        mov ax,[mvx]
        cmp ax,0
        je .xdone
        jl .goleft
        mov ax,[mx]
        add ax,13               ; right edge of the hitbox
        push ax
        call HitColumn
        or ax,ax
        jz .xdone
        mov ax,[mx]
        add ax,13
        mov cl,4
        sar ax,cl
        shl ax,cl
        sub ax,14               ; stand against the wall
        mov [mx],ax
        mov byte [mxf],0
        mov word [mvx],0
        jmp .xdone
.goleft:
        mov ax,[mx]
        add ax,2                ; left edge of the hitbox
        push ax
        call HitColumn
        or ax,ax
        jz .xdone
        mov ax,[mx]
        add ax,2
        mov cl,4
        sar ax,cl
        inc ax
        shl ax,cl
        sub ax,2
        mov [mx],ax
        mov byte [mxf],0
        mov word [mvx],0
.xdone:
        mov ax,[camx]           ; invisible wall on the left of the screen
        cmp [mx],ax
        jge .l1
        mov [mx],ax
        mov byte [mxf],0
        mov word [mvx],0
.l1:    cmp word [mx],WORLDW-16 ; end of the level on the right
        jle .l2
        mov word [mx],WORLDW-16
        mov byte [mxf],0
        mov word [mvx],0
.l2:
        ; ---- jump (only from the ground), variable height, gravity
        cmp byte [mground],0
        je .nojump
        PUSHI SC_SPACE
        call GetHit
        or al,al
        jz .nojump
        mov word [mvy],JUMPV
        mov byte [mground],0
.nojump:
        mov ax,[mvy]
        cmp ax,0
        jge .grav
        cmp byte [keys+SC_SPACE],0
        jne .grav
        cmp ax,CUTOFF
        jge .grav
        mov ax,CUTOFF           ; key released while rising: cut the jump short
.grav:  add ax,GRAVITY
        cmp ax,MAXFALL
        jle .gok
        mov ax,MAXFALL
.gok:   mov [mvy],ax
        mov [mlastvy],ax
        mov ax,[my]
        mov [mprevfeet],ax
        ; ---- now y
        mov bx,[mvy]
        mov ax,bx
        mov cl,8
        sar ax,cl
        add [myf],bl
        adc ax,0
        add [my],ax
        cmp word [mvy],0
        jl .rising
        ; falling: is there a solid tile under the feet?
        mov ax,[mx]
        add ax,2
        push ax
        push word [my]
        call SolidAt
        mov bx,ax
        mov ax,[mx]
        add ax,13
        push ax
        push word [my]
        call SolidAt
        or ax,bx
        jz .air
        mov ax,[my]
        and ax,0xFFF0           ; put him on top of the tile
        mov [my],ax
        mov byte [myf],0
        mov word [mvy],0
        mov byte [mground],1
        mov byte [chain],0
        jmp .ydone
.air:   mov byte [mground],0
        jmp .ydone
.rising:
        mov byte [mground],0
        mov dx,[my]
        sub dx,[mh]             ; y of the top of his head
        mov ax,[mx]
        add ax,2
        push ax
        push dx
        call SolidAt
        mov bx,ax
        mov ax,[mx]
        add ax,13
        push ax
        push dx
        call SolidAt
        or bx,ax
        jz .ydone
        mov cl,4                ; head hit a solid tile: stop rising
        mov ax,dx
        sar ax,cl
        inc ax
        shl ax,cl
        add ax,[mh]
        mov [my],ax
        mov byte [myf],0
        mov word [mvy],0
        mov ax,[mx]             ; trigger the block under the centre of his head
        add ax,8
        push ax
        push dx
        call SolidAt
        or ax,ax
        jz .ydone
        mov cl,4
        mov ax,[mx]
        add ax,8
        sar ax,cl
        push ax                 ; column
        mov ax,dx
        sar ax,cl
        push ax                 ; row
        call BlockHit
.ydone:
        ; ---- pit: the top of Mario is below the bottom of the map
        mov ax,[my]
        sub ax,[mh]
        cmp ax,VIEWH
        jl .out
        PUSHI 1
        call Die
.out:   pop dx
        pop cx
        pop bx
        pop ax
        ret

; ----------------------------------------------------------------------------
;  ENEMIES, SHELLS, MUSHROOMS  (Module 11)   one fixed-size record per entity
; ----------------------------------------------------------------------------
; Fall(rec): gravity for an entity - 4 pixels per frame when there is no floor
Fall:
        push bp
        mov bp,sp
        push ax
        push bx
        mov bx,[bp+4]
        mov ax,[bx+E_X]
        add ax,8
        push ax
        push word [bx+E_Y]
        call SolidAt
        or ax,ax
        jnz .out
        add word [bx+E_Y],4
        mov ax,[bx+E_X]
        add ax,8
        push ax
        push word [bx+E_Y]
        call SolidAt
        or ax,ax
        jz .out
        and word [bx+E_Y],0xFFF0
.out:   pop bx
        pop ax
        pop bp
        ret 2

; OtherAhead(rec) -> AX = 1 if another walking enemy or still shell overlaps this one
OtherAhead:
        push bp
        mov bp,sp
        push bx
        push cx
        push dx
        push si
        mov si,[bp+4]
        mov bx,enemies
        mov cx,MAXENT
.l:     cmp bx,si
        je .n
        mov al,[bx+E_TYPE]
        cmp al,1
        jb .n
        cmp al,2
        ja .n
        mov al,[bx+E_STATE]
        cmp al,1
        je .chk
        cmp al,3
        jne .n
.chk:   mov ax,[bx+E_X]
        sub ax,[si+E_X]
        jge .p1
        neg ax
.p1:    cmp ax,12
        jge .n
        mov ax,[bx+E_Y]
        sub ax,[si+E_Y]
        jge .p2
        neg ax
.p2:    cmp ax,12
        jge .n
        mov ax,1
        jmp .out
.n:     add bx,RECSIZE
        loop .l
        xor ax,ax
.out:   pop si
        pop dx
        pop cx
        pop bx
        pop bp
        ret 2

; WalkStep(rec, speed, flags): move one step in the record's direction and turn
;   round at walls.  flags bit0 = also turn at platform edges, bit1 = also turn
;   at other enemies.
WalkStep:
        push bp
        mov bp,sp
        push ax
        push bx
        push dx
        mov bx,[bp+8]
        push word [bx+E_X]      ; old position, in case we have to step back
        mov al,[bx+E_XF]
        xor ah,ah
        push ax
        mov ax,[bp+6]
        cmp byte [bx+E_DIR],0
        jne .left
        add [bx+E_XF],al
        mov al,ah
        mov ah,0
        adc [bx+E_X],ax
        jmp .stepped
.left:  sub [bx+E_XF],al
        mov al,ah
        mov ah,0
        sbb [bx+E_X],ax
.stepped:
        mov dx,[bx+E_X]         ; x of the leading edge
        cmp byte [bx+E_DIR],0
        jne .lead
        add dx,15
.lead:  mov ax,[bx+E_Y]
        sub ax,8
        push dx
        push ax
        call SolidAt            ; wall in front?
        or ax,ax
        jnz .turn
        test word [bp+4],1
        jz .noedge
        mov ax,[bx+E_X]
        add ax,8
        push ax
        push word [bx+E_Y]
        call SolidAt            ; only when standing on something
        or ax,ax
        jz .noedge
        push dx
        push word [bx+E_Y]
        call SolidAt            ; floor in front?
        or ax,ax
        jz .turn
.noedge:
        test word [bp+4],2
        jz .done
        push bx
        call OtherAhead
        or ax,ax
        jz .done
.turn:  pop ax                  ; undo the step and face the other way
        mov [bx+E_XF],al
        pop ax
        mov [bx+E_X],ax
        xor byte [bx+E_DIR],1
        jmp .out
.done:  add sp,4
.out:   pop dx
        pop bx
        pop ax
        pop bp
        ret 6

; UpdateOne(rec): one entity for one frame
UpdateOne:
        push bp
        mov bp,sp
        push ax
        push bx
        push dx
        mov bx,[bp+4]
        cmp byte [bx+E_TYPE],0
        jne .jump_fix_2018 ; 8086: skip long jump when condition is false
        jmp near .out
.jump_fix_2018:
        mov ax,[camx]           ; far left of the screen or fallen out of the map: remove
        sub ax,32
        cmp [bx+E_X],ax
        jl .remove
        cmp word [bx+E_Y],232
        jg .remove
        cmp byte [bx+E_TYPE],3
        jne .jump_fix_2026 ; 8086: skip long jump when condition is false
        jmp near .mush
.jump_fix_2026:
        mov al,[bx+E_STATE]
        cmp al,0
        je .wait
        cmp al,1
        je .walk
        cmp al,2
        je .flat
        cmp al,3
        je .still
        jmp .slide
.remove:
        mov byte [bx+E_TYPE],0
        jmp .out
.wait:  mov ax,[bx+E_X]         ; starts walking when within one tile of the screen
        sub ax,[camx]
        cmp ax,336
        jge .out
        mov byte [bx+E_STATE],1
        mov byte [bx+E_DIR],1
        jmp .out
.flat:  dec byte [bx+E_TIMER]
        jnz .out
        mov byte [bx+E_TYPE],0
        jmp .out
.still: push bx
        call Fall
        cmp byte [bx+E_GRACE],0
        je .out
        dec byte [bx+E_GRACE]
        jmp .out
.slide: push bx
        call Fall
        cmp byte [bx+E_GRACE],0
        je .s1
        dec byte [bx+E_GRACE]
.s1:    push bx
        PUSHI SHELL_SPD
        PUSHI 0
        call WalkStep
        jmp .out
.walk:  push bx
        call Fall
        mov dx,2                ; goomba: turn at other enemies
        mov ax,GOOMBA_SPD
        cmp byte [bx+E_TYPE],2
        jne .w1
        mov dx,3                ; koopa: also turns at platform edges
        mov ax,KOOPA_SPD
.w1:    push bx
        push ax
        push dx
        call WalkStep
        jmp .out
.mush:  push bx
        call Fall
        push bx
        PUSHI MUSH_SPD
        PUSHI 0
        call WalkStep
.out:   pop dx
        pop bx
        pop ax
        pop bp
        ret 2
; Name: UpdateEnemies
; Purpose: Update each record in the entity table once per call.
; Inputs: The enemies table with MAXENT records of RECSIZE bytes each.
; Outputs: Calls UpdateOne for each record, which can update entity state.
; Registers changed: BX and CX are restored by this loop.
; There is no register return value.
UpdateEnemies:
        push bx
        push cx
        mov bx,enemies
        mov cx,MAXENT
.l:     push bx
        call UpdateOne
        add bx,RECSIZE
        loop .l
        pop cx
        pop bx
        ret

; ----------------------------------------------------------------------------
;  MARIO AGAINST EVERYTHING  (Modules 11, 12)
; ----------------------------------------------------------------------------
; Overlap(rec, height) -> AX = 1 if the entity's box (12 wide, "height" tall) touches Mario's
Overlap:
        push bp
        mov bp,sp
        push bx
        push dx
        mov bx,[bp+6]
        mov ax,[bx+E_X]
        sub ax,12
        cmp [mx],ax
        jle .no
        add ax,24
        cmp [mx],ax
        jge .no
        mov ax,[bx+E_Y]
        sub ax,[bp+4]
        cmp [my],ax             ; Mario's feet below the entity's top
        jle .no
        mov ax,[my]
        sub ax,[mh]
        cmp ax,[bx+E_Y]         ; Mario's head above the entity's feet
        jge .no
        mov ax,1
        jmp .out
.no:    xor ax,ax
.out:   pop dx
        pop bx
        pop bp
        ret 4
; Name: StompTest
; Purpose: Decide whether an enemy contact qualifies as a stomp.
; Inputs: [BP+6] = entity record address, [BP+4] = player height.
; Also reads previous vertical velocity and previous feet position.
; Outputs: AX = 1 if falling and the previous feet position passes
; the entity-height test. AX = 0 otherwise.
; Registers changed: AX. BX and BP are restored. RET 4 removes arguments
StompReward:
        push bp
        mov bp,sp
        push ax
        push bx
        push si
        mov bx,[bp+6]
        mov al,[chain]
        cmp al,10
        jb .pts
        call AddLife            ; 11th stomp in one jump: 1-UP
        jmp .bounce
.pts:   xor ah,ah
        shl ax,1
        mov si,ax
        push word [stomp_tab+si]
        call AddScore
.bounce:
        cmp byte [chain],11
        jae .nc
        inc byte [chain]
.nc:    mov word [mvy],BOUNCE
        cmp byte [keys+SC_SPACE],0
        je .b2
        mov word [mvy],BOUNCEHI
.b2:    mov ax,[bx+E_Y]         ; stand on top of the enemy
        sub ax,[bp+4]
        mov [my],ax
        mov byte [myf],0
        mov byte [mground],0
        pop si
        pop bx
        pop ax
        pop bp
        ret 4

; StompTest(rec, height) -> AX = 1 if Mario is falling and his feet were above the
;   upper half of the entity in the previous frame
StompTest:
        push bp
        mov bp,sp
        push bx
        mov bx,[bp+6]
        xor ax,ax
        cmp word [mlastvy],0
        jle .out
        mov ax,[bx+E_Y]
        sub ax,[bp+4]
        add ax,8
        cmp [mprevfeet],ax
        mov ax,0
        jg .out
        mov ax,1
.out:   pop bx
        pop bp
        ret 4

; EntVsMario(rec): stomp, hurt, kick, collect
EntVsMario:
        push bp
        mov bp,sp
        push ax
        push bx
        push dx
        mov bx,[bp+4]
        mov al,[bx+E_TYPE]
        or al,al
        jnz .jump_fix_2206 ; 8086: skip long jump when condition is false
        jmp near .out
.jump_fix_2206:
        mov ah,[bx+E_STATE]
        cmp al,3
        jne .jump_fix_2209 ; 8086: skip long jump when condition is false
        jmp near .mush
.jump_fix_2209:
        cmp ah,1
        je .walker
        cmp ah,3
        je .still
        cmp ah,4
        je .slider
        jmp .out
.walker:
        mov dx,16
        push bx
        push dx
        call Overlap
        or ax,ax
        jnz .jump_fix_2223 ; 8086: skip long jump when condition is false
        jmp near .out
.jump_fix_2223:
        push bx
        push dx
        call StompTest
        or ax,ax
        jz .hurt
        cmp byte [bx+E_TYPE],2
        je .kstomp
        mov byte [bx+E_STATE],2         ; goomba: flattened
        mov byte [bx+E_TIMER],FLAT_TIME
        jmp .reward
.kstomp:
        mov byte [bx+E_STATE],3         ; koopa: becomes a shell
        mov byte [bx+E_GRACE],GRACE_TIME
.reward:
        push bx
        push dx
        call StompReward
        jmp .out
.hurt:  call Hurt
        jmp .out
.still: cmp byte [bx+E_GRACE],0
        jne .out
        mov dx,10
        push bx
        push dx
        call Overlap
        or ax,ax
        jz .out
        mov byte [bx+E_DIR],1           ; kick it away from Mario
        mov ax,[mx]
        cmp ax,[bx+E_X]
        jge .k1
        mov byte [bx+E_DIR],0
.k1:    mov byte [bx+E_STATE],4
        mov byte [bx+E_GRACE],GRACE_TIME
        PUSHI 400
        call AddScore
        jmp .out
.slider:
        cmp byte [bx+E_GRACE],0
        jne .out
        mov dx,10
        push bx
        push dx
        call Overlap
        or ax,ax
        jz .out
        push bx
        push dx
        call StompTest
        or ax,ax
        jz .hurt
        mov byte [bx+E_STATE],3         ; stomping a sliding shell stops it
        mov byte [bx+E_GRACE],GRACE_TIME
        jmp .reward
.mush:  mov dx,16
        push bx
        push dx
        call Overlap
        or ax,ax
        jz .out
        mov byte [bx+E_TYPE],0
        PUSHI 1000
        call AddScore
        cmp byte [mhp],2
        je .out
        mov byte [mhp],2                ; Small -> Super, feet stay fixed
        mov word [mh],32
.out:   pop dx
        pop bx
        pop ax
        pop bp
        ret 2

; ShellHits: a sliding shell removes every walking enemy / still shell it touches (+500)
ShellHits:
        push ax
        push bx
        push cx
        push dx
        push si
        mov bx,enemies
        mov cx,MAXENT
.a:     cmp byte [bx+E_TYPE],2
        jne .na
        cmp byte [bx+E_STATE],4
        jne .na
        mov si,enemies
        mov dx,MAXENT
.b:     cmp si,bx
        je .nb
        mov al,[si+E_TYPE]
        cmp al,1
        jb .nb
        cmp al,2
        ja .nb
        mov al,[si+E_STATE]
        cmp al,1
        je .chk
        cmp al,3
        jne .nb
.chk:   mov ax,[si+E_X]
        sub ax,[bx+E_X]
        jge .p1
        neg ax
.p1:    cmp ax,12
        jge .nb
        mov ax,[si+E_Y]
        sub ax,[bx+E_Y]
        jge .p2
        neg ax
.p2:    cmp ax,12
        jge .nb
        mov byte [si+E_TYPE],0
        PUSHI 500
        call AddScore
.nb:    add si,RECSIZE
        dec dx
        jnz .b
.na:    add bx,RECSIZE
        loop .a
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; CollectTiles: coins lying on the map and the flag pole
CollectTiles:
        push ax
        push bx
        push cx
        push dx
        push si
        push di
        mov cl,4
        mov ax,[mx]
        add ax,2
        sar ax,cl
        mov si,ax               ; first column
        mov ax,[mx]
        add ax,13
        sar ax,cl
        mov [ct_lastc],ax
        mov ax,[my]
        sub ax,[mh]
        cmp ax,0
        jge .t1
        xor ax,ax
.t1:    sar ax,cl
        mov di,ax               ; first row
        mov ax,[my]
        dec ax
        sar ax,cl
        mov [ct_lastr],ax
.row:   mov dx,si
.col:   push dx
        push di
        call TilePtr
        mov bx,ax
        mov al,[bx]
        cmp al,T_COIN
        jne .notcoin
        mov byte [bx],T_SKY
        PUSHI 200
        call AddScore
        call AddCoin
        jmp .next
.notcoin:
        cmp al,T_POLE
        jne .next
        mov ax,[my]
        dec ax
        mov cl,4
        shr ax,cl
        push ax
        call StartWin
        jmp .out
.next:  inc dx
        cmp dx,[ct_lastc]
        jle .col
        inc di
        cmp di,[ct_lastr]
        jle .row
.out:   pop di
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; ResolveMario: step 5 of the frame order
ResolveMario:
        push bx
        push cx
        call CollectTiles
        cmp byte [state],ST_PLAYING
        jne .out
        mov bx,enemies
        mov cx,MAXENT
.l:     push bx
        call EntVsMario
        cmp byte [state],ST_PLAYING
        jne .out
        add bx,RECSIZE
        loop .l
        call ShellHits
.out:   pop cx
        pop bx
        ret
; Name: UpdateClock
; Purpose: Scroll right when the player passes screen x = 160.
; Inputs: [mx] = player world x, [camx] = current camera x.
; Outputs: Updates [camx] only when the new position is farther right.
; The new camera position is capped at MAXCAM.
; Registers changed: AX is restored. Arithmetic flags may change.
UpdateClock:
        push ax
        push bx
        mov ax,[ticks]
        mov bx,ax
        sub ax,[clkprev]
        mov [clkprev],bx
        add [clkacc],ax
        cmp word [clkacc],TICKS_SEC
        jb .out
        sub word [clkacc],TICKS_SEC
        dec word [timeleft]
        jnz .out
        PUSHI 0
        call Die                ; time is up
.out:   pop bx
        pop ax
        ret

; UpdateCamera (section 5.3): follow at screen x 160, never go back, stop at 640
UpdateCamera:
        push ax
        mov ax,[mx]
        sub ax,[camx]
        cmp ax,160
        jle .out
        mov ax,[mx]
        sub ax,160
        cmp ax,MAXCAM
        jle .m
        mov ax,MAXCAM
.m:     cmp ax,[camx]
        jle .out
        mov [camx],ax
.out:   pop ax
        ret

; ResetLevel: working map <- original map (REP MOVSW), enemies and hero to the start
; Name: ResetLevel
; Purpose: Restore the level for a new attempt.
; Inputs: Original map, initial enemy table and current tick count.
; Requires DF = 0 for the forward map copy and entity table clear.
; Outputs: Resets the working map, entities, player, camera, clock
; and key state. NewGame separately resets score, coins and lives.
; Registers changed: AX, CX, SI, DI and ES are restored.
ResetLevel:
        push ax
        push cx
        push si
        push di
        push es
        push cs
        pop es
        mov si,map_orig
        mov di,map_work
        mov cx,MAPSIZE/2
        rep movsw
        mov di,enemies
        xor ax,ax
        mov cx,MAXENT*RECSIZE/2
        rep stosw
        mov si,enemy_init
        mov di,enemies
.e:     mov al,[si]
        or al,al
        jz .edone
        mov [di+E_TYPE],al
        mov byte [di+E_STATE],0
        mov byte [di+E_DIR],1
        mov al,[si+1]
        xor ah,ah
        mov cl,4
        shl ax,cl
        mov [di+E_X],ax
        mov word [di+E_Y],FEET0
        add si,2
        add di,RECSIZE
        jmp .e
.edone: mov word [mx],START_X
        mov byte [mxf],0
        mov word [my],FEET0
        mov byte [myf],0
        mov word [mvx],0
        mov word [mvy],0
        mov word [mface],0
        mov byte [mground],1
        mov byte [mhp],1
        mov word [mh],16
        mov word [minvul],0
        mov byte [chain],0
        mov byte [mvis],1
        mov word [camx],0
        mov word [timeleft],300
        mov word [clkacc],0
        mov ax,[ticks]
        mov [clkprev],ax
        mov byte [popt],0
        mov word [flagy],40
        call ClearKeys
        pop es
        pop di
        pop si
        pop cx
        pop ax
        ret

; NewGame: 3 lives, score 0, coins 0 and a fresh level
NewGame:
        mov byte [lives],3
        mov word [score],0
        mov word [score+2],0
        mov byte [coins],0
        call ResetLevel
        ret

; ----------------------------------------------------------------------------
;  SCREENS  (Module 14)
; ----------------------------------------------------------------------------
; DrawSpriteBig(sprite, x, y): a 16x16 sprite drawn twice as large (life-lost screen)
DrawSpriteBig:
        push bp
        mov bp,sp
        push ax
        push bx
        push cx
        push dx
        push si
        mov si,[bp+8]
        xor dx,dx               ; row
.row:   xor bx,bx               ; column
.col:   mov al,[si]
        inc si
        or al,al
        jz .skip
        mov [tmpc],al
        mov ax,bx
        shl ax,1
        add ax,[bp+6]
        push ax                 ; x
        mov ax,dx
        shl ax,1
        add ax,[bp+4]
        push ax                 ; y
        PUSHI 2
        PUSHI 2
        xor ah,ah
        mov al,[tmpc]
        push ax                 ; colour
        call FillRect
.skip:  inc bx
        cmp bx,16
        jb .col
        inc dx
        cmp dx,16
        jb .row
        pop si
        pop dx
        pop cx
        pop bx
        pop ax
        pop bp
        ret 6

; Text(x, y, string, colour): a small 8x8 text, used by the screens
%macro TEXT 4
        mov ax,%1
        push ax
        mov ax,%2
        push ax
        mov ax,%3
        push ax
        mov ax,%4
        push ax
        mov ax,1
        push ax
        mov ax,8
        push ax
        call DrawText
%endmacro
; BIGTEXT x, y, string, colour, pitch: scale 2
%macro BIGTEXT 5
        mov ax,%1
        push ax
        mov ax,%2
        push ax
        mov ax,%3
        push ax
        mov ax,%4
        push ax
        mov ax,2
        push ax
        mov ax,%5
        push ax
        call DrawText
%endmacro

; Frame(x, y, w, h, thickness, colour): a rectangle outline made of four FillRects
Frame:
        push bp
        mov bp,sp
        push ax
        push bx
        push word [bp+14]       ; top
        push word [bp+12]
        push word [bp+10]
        push word [bp+6]
        push word [bp+4]
        call FillRect
        mov ax,[bp+12]          ; bottom
        add ax,[bp+8]
        sub ax,[bp+6]
        push word [bp+14]
        push ax
        push word [bp+10]
        push word [bp+6]
        push word [bp+4]
        call FillRect
        push word [bp+14]       ; left
        push word [bp+12]
        push word [bp+6]
        push word [bp+8]
        push word [bp+4]
        call FillRect
        mov ax,[bp+14]          ; right
        add ax,[bp+10]
        sub ax,[bp+6]
        push ax
        push word [bp+12]
        push word [bp+6]
        push word [bp+8]
        push word [bp+4]
        call FillRect
        pop bx
        pop ax
        pop bp
        ret 12

; DrawTitle: brick border, SUPER MARIO logo, menu box, Mario and a Goomba on the ground
DrawTitle:
        push ax
        push bx
        push cx
        push dx
        PUSHI C_SKY
        call ClearFrame
        xor bx,bx               ; top and bottom brick rows
.b1:    PUSHI spr_t_brick
        push bx
        PUSHI 0
        call DrawTile
        PUSHI spr_t_brick
        push bx
        PUSHI 176
        call DrawTile
        add bx,16
        cmp bx,320
        jb .b1
        mov bx,16               ; left and right brick columns
.b2:    PUSHI spr_t_brick
        PUSHI 0
        push bx
        call DrawTile
        PUSHI spr_t_brick
        PUSHI 304
        push bx
        call DrawTile
        add bx,16
        cmp bx,176
        jb .b2
        mov bx,16               ; ground strip
.b3:    PUSHI spr_t_ground
        push bx
        PUSHI 160
        call DrawTile
        add bx,16
        cmp bx,304
        jb .b3
        PUSHI spr_sm_stand      ; Mario and a Goomba
        PUSHI 36
        PUSHI 144
        PUSHI 16
        PUSHI 16
        PUSHI 0
        call DrawSprite
        PUSHI spr_goomba
        PUSHI 250
        PUSHI 144
        PUSHI 16
        PUSHI 16
        PUSHI 0
        call DrawSprite
        PUSHI spr_title         ; logo bitmap 200 x 26
        PUSHI 60
        PUSHI 34
        PUSHI 200
        PUSHI 26
        PUSHI 0
        call DrawSprite
        TEXT 112,72,txt_engine16,C_WHITE
        PUSHI 95                ; menu box
        PUSHI 100
        PUSHI 130
        PUSHI 50
        PUSHI C_WHITE
        call FillRect
        PUSHI 96
        PUSHI 101
        PUSHI 128
        PUSHI 48
        PUSHI C_BLACK
        call FillRect
        mov dx,C_WHITE          ; START GAME (gold when selected)
        cmp byte [menusel],0
        jne .m1
        mov dx,C_GOLD
        PUSHI 108
        PUSHI 108
        PUSHI txt_arrow
        PUSHI C_GOLD
        PUSHI 1
        PUSHI 8
        call DrawText
.m1:    PUSHI 124
        PUSHI 108
        PUSHI txt_start
        push dx
        PUSHI 1
        PUSHI 8
        call DrawText
        mov dx,C_WHITE          ; EXIT
        cmp byte [menusel],1
        jne .m2
        mov dx,C_GOLD
        PUSHI 108
        PUSHI 131
        PUSHI txt_arrow
        PUSHI C_GOLD
        PUSHI 1
        PUSHI 8
        call DrawText
.m2:    PUSHI 124
        PUSHI 131
        PUSHI txt_exit
        push dx
        PUSHI 1
        PUSHI 8
        call DrawText
        TEXT 64,165,txt_credit,C_WHITE
        pop dx
        pop cx
        pop bx
        pop ax
        ret

; DimFrame: make the picture darker (adds 64 to every colour: palette 64..127 are dark copies)
DimFrame:
        push ax
        push cx
        push di
        push es
        mov es,[fbseg]
        mov di,5120             ; skip the HUD strip
        mov cx,28160
.l:     add word [es:di],0x4040
        inc di
        inc di
        loop .l
        pop es
        pop di
        pop cx
        pop ax
        ret

DrawPause:
        call DimFrame
        PUSHI 80
        PUSHI 75
        PUSHI 160
        PUSHI 50
        PUSHI C_WHITE
        call FillRect
        PUSHI 81
        PUSHI 76
        PUSHI 158
        PUSHI 48
        PUSHI C_BLACK
        call FillRect
        BIGTEXT 100,84,txt_paused,C_GOLD,20
        TEXT 92,109,txt_resume,C_WHITE
        ret

DrawLifeLost:
        PUSHI C_BLACK
        call ClearFrame
        PUSHI 70
        PUSHI 19
        PUSHI txt_world11
        PUSHI C_WHITE
        PUSHI 3
        PUSHI 20
        call DrawText
        PUSHI spr_sm_stand
        PUSHI 57
        PUSHI 66
        call DrawSpriteBig
        BIGTEXT 163,77,txt_x,C_WHITE,16
        mov byte [numbuf],' '
        PUSHI numbuf
        PUSHI 2
        xor ah,ah
        mov al,[lives]
        push ax
        PUSHI 0
        call FormatNum
        mov ax,numbuf
        push ax
        call StripZeros
        push ax
        pop bx
        PUSHI 217
        PUSHI 77
        push bx
        PUSHI C_WHITE
        PUSHI 2
        PUSHI 16
        call DrawText
        BIGTEXT 90,144,txt_liveslft,C_GOLD,14
        ret

DrawLevelEnd:
        PUSHI C_NAVY
        call ClearFrame
        PUSHI 16
        PUSHI 16
        PUSHI 288
        PUSHI 168
        PUSHI 3
        PUSHI C_GOLD
        call Frame
        BIGTEXT 55,32,txt_levdone,C_GOLD,14
        TEXT 65,66,txt_score,C_WHITE
        TEXT 65,84,txt_coins2,C_WHITE
        TEXT 65,102,txt_timeleft,C_WHITE
        TEXT 65,120,txt_timebonus,C_WHITE
        TEXT 65,138,txt_final,C_WHITE
        TEXT 72,168,txt_enter,C_LGREEN
        ; SCORE (before the bonus)
        PUSHI numbuf
        PUSHI 6
        push word [prescore]
        push word [prescore+2]
        call FormatNum
        TEXT 150,66,numbuf,C_WHITE
        ; COINS x 12
        mov byte [numbuf],'x'
        mov byte [numbuf+1],' '
        mov ax,numbuf+2
        push ax
        PUSHI 2
        xor ah,ah
        mov al,[coins]
        push ax
        PUSHI 0
        call FormatNum
        TEXT 150,84,numbuf,C_WHITE
        ; TIME LEFT: t  x 50 = bonus
        mov ax,tl_buf
        push ax
        PUSHI 3
        push word [timeleft]
        PUSHI 0
        call FormatNum
        mov ax,tl_buf
        push ax
        call SpaceZeros
        TEXT 150,102,tl_buf,C_WHITE
        TEXT 174,102,txt_x50,C_WHITE
        PUSHI numbuf
        PUSHI 5
        push word [bonus]
        PUSHI 0
        call FormatNum
        mov ax,numbuf
        push ax
        call StripZeros
        push ax
        pop bx
        PUSHI 238
        PUSHI 102
        push bx
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 8
        call DrawText
        ; TIME BONUS + bonus
        mov byte [numbuf2],'+'
        mov byte [numbuf2+1],' '
        mov ax,numbuf2+2
        push ax
        PUSHI 5
        push word [bonus]
        PUSHI 0
        call FormatNum
        mov ax,numbuf2+2
        push ax
        call StripZeros
        push ax
        pop bx
        PUSHI 150
        PUSHI 120
        PUSHI txt_plus
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 8
        call DrawText
        PUSHI 166
        PUSHI 120
        push bx
        PUSHI C_WHITE
        PUSHI 1
        PUSHI 8
        call DrawText
        ; FINAL SCORE (gold)
        PUSHI numbuf
        PUSHI 6
        push word [score]
        push word [score+2]
        call FormatNum
        TEXT 168,138,numbuf,C_GOLD
        ret

DrawGameOver:
        PUSHI C_BLACK
        call ClearFrame
        PUSHI 30
        PUSHI 26
        PUSHI 260
        PUSHI 150
        PUSHI 2
        PUSHI C_RED
        call Frame
        BIGTEXT 70,57,txt_gameover,C_RED,20
        TEXT 76,98,txt_finalscore,C_WHITE
        PUSHI numbuf
        PUSHI 6
        push word [score]
        push word [score+2]
        call FormatNum
        TEXT 180,98,numbuf,C_WHITE
        TEXT 68,118,txt_coinstime,C_GOLD
        mov byte [numbuf],' '
        PUSHI numbuf
        PUSHI 2
        xor ah,ah
        mov al,[coins]
        push ax
        PUSHI 0
        call FormatNum
        TEXT 124,118,numbuf,C_GOLD
        PUSHI numbuf
        PUSHI 3
        push word [timeleft]
        PUSHI 0
        call FormatNum
        TEXT 232,118,numbuf,C_GOLD
        TEXT 60,148,txt_entertitle,C_LGREEN
        ret

; ----------------------------------------------------------------------------
;  STATE HANDLERS  (Module 15)  - one per state, called through state_table
; ----------------------------------------------------------------------------
; Name: st_title
; Purpose: Handle title-menu input and redraw the title when needed.
; Inputs: Up, Down, Enter and Esc key presses and current menu selection.
; Outputs: Updates the selection, starts a new game, requests exit,
; or redraws the title screen.
; Registers changed: AX can change. No register return value.
st_title:
        PUSHI SC_UP
        call GetHit
        or al,al
        jz .nu
        mov byte [menusel],0
        mov byte [needdraw],1
.nu:    PUSHI SC_DOWN
        call GetHit
        or al,al
        jz .nd
        mov byte [menusel],1
        mov byte [needdraw],1
.nd:    PUSHI SC_ENTER
        call GetHit
        or al,al
        jz .ne
        cmp byte [menusel],0
        jne .exit
        call NewGame
        mov ax,[ticks]
        mov [clkprev],ax
        mov byte [state],ST_PLAYING
        ret
.exit:  mov byte [state],ST_EXIT
        ret
.ne:    PUSHI SC_ESC
        call GetHit
        or al,al
        jz .draw
        mov byte [state],ST_EXIT
        ret
.draw:  cmp byte [needdraw],0
        je .out
        mov byte [needdraw],0
        call DrawTitle
        call CopyFrame
.out:   ret

st_playing:
        PUSHI SC_ESC
        call GetHit
        or al,al
        jz .e1
        mov byte [state],ST_TITLE
        mov byte [needdraw],1
        ret
.e1:    PUSHI SC_P
        call GetHit
        or al,al
        jz .go
        mov byte [state],ST_PAUSED
        mov byte [needdraw],1
        ret
.go:    call UpdateMario        ; 3. Mario
        cmp byte [state],ST_PLAYING
        jne .draw
        call UpdateEnemies      ; 4. enemies, shells, mushrooms
        call ResolveMario       ; 5. stomp, damage, kick, collect, blocks
        cmp byte [state],ST_PLAYING
        jne .draw
        call UpdateClock        ; 6. clock and invulnerability
        cmp word [minvul],0
        je .c1
        dec word [minvul]
.c1:    cmp byte [popt],0
        je .c2
        dec byte [popt]
.c2:    call UpdateCamera       ; 8. camera
.draw:  call DrawScene          ; 9. draw everything into the frame buffer
        call CopyFrame          ; 10. copy it to video memory
        ret

st_paused:
        PUSHI SC_P
        call GetHit
        or al,al
        jz .e
        mov byte [state],ST_PLAYING
        mov ax,[ticks]
        mov [clkprev],ax
        ret
.e:     PUSHI SC_ESC
        call GetHit
        or al,al
        jz .d
        mov byte [state],ST_TITLE
        mov byte [needdraw],1
        ret
.d:     cmp byte [needdraw],0
        je .out
        mov byte [needdraw],0
        call DrawPause
        call CopyFrame
.out:   ret

st_dying:
        inc word [stimer]
        mov ax,[mvy]            ; falls with gravity and no collisions
        add ax,GRAVITY
        cmp ax,MAXFALL
        jle .g
        mov ax,MAXFALL
.g:     mov [mvy],ax
        mov bx,ax
        mov cl,8
        sar ax,cl
        add [myf],bl
        adc ax,0
        add [my],ax
        call DrawScene
        call CopyFrame
        cmp word [stimer],27    ; about 1.5 s
        jb .out
        cmp word [my],232
        jle .out
        call ClearKeys
        dec byte [lives]
        jz .over
        mov byte [state],ST_LIFELOST
        mov word [stimer],36    ; about 2 s
        mov byte [needdraw],1
        ret
.over:  mov byte [state],ST_GAMEOVER
        mov byte [needdraw],1
.out:   ret

st_lifelost:
        cmp byte [needdraw],0
        je .w
        mov byte [needdraw],0
        call DrawLifeLost
        call CopyFrame
.w:     dec word [stimer]
        jnz .out
        call ResetLevel         ; score and coins stay, everything else restarts
        mov byte [state],ST_PLAYING
.out:   ret

st_win:
        cmp byte [wphase],0
        je .slide
        cmp byte [wphase],1
        je .walk
        dec word [stimer]       ; phase 2: Mario is inside the castle
        jz .jump_fix_3147 ; 8086: skip long jump when condition is false
        jmp near .draw
.jump_fix_3147:
        mov ax,[timeleft]       ; time bonus = seconds * 50
        mov cx,50
        mul cx
        mov [bonus],ax
        mov ax,[score]
        mov [prescore],ax
        mov ax,[score+2]
        mov [prescore+2],ax
        push word [bonus]
        call AddScore
        call ClearKeys
        mov byte [state],ST_LEVELEND
        mov byte [needdraw],1
        ret
.slide: cmp word [my],144       ; slide down the pole
        jge .tow
        add word [my],4
        add word [flagy],4
        cmp word [my],144
        jle .draw
        mov word [my],144
        jmp .draw
.tow:   mov byte [wphase],1
        jmp .draw
.walk:  mov word [mvx],0x0200   ; walk to the castle door
        add word [mx],2
        cmp word [my],FEET0
        jge .w1
        add word [my],4
        cmp word [my],FEET0
        jle .w1
        mov word [my],FEET0
.w1:    cmp word [mx],936
        jl .draw
        mov byte [mvis],0
        mov byte [wphase],2
        mov word [stimer],18
.draw:  cmp word [flagy],136
        jle .d2
        mov word [flagy],136
.d2:    call DrawScene
        call CopyFrame
        ret

st_levelend:
        cmp byte [needdraw],0
        je .k
        mov byte [needdraw],0
        call DrawLevelEnd
        call CopyFrame
.k:     PUSHI SC_ENTER
        call GetHit
        or al,al
        jz .out
        mov byte [state],ST_TITLE
        mov byte [needdraw],1
.out:   ret

st_gameover:
        cmp byte [needdraw],0
        je .k
        mov byte [needdraw],0
        call DrawGameOver
        call CopyFrame
.k:     PUSHI SC_ENTER
        call GetHit
        or al,al
        jz .out
        mov byte [state],ST_TITLE
        mov byte [needdraw],1
.out:   ret

st_exit:
        ret

; ----------------------------------------------------------------------------
;  DATA  (Module 1): grouped by purpose
; ----------------------------------------------------------------------------
fbseg       dw 0                ; segment of the frame buffer
old08       dd 0                ; saved timer vector
old09       dd 0                ; saved keyboard vector
ticks       dw 0                ; timer tick counter (18.2 per second)
frame_tick  dw 0
state       db ST_TITLE
needdraw    db 1
menusel     db 0
stimer      dw 0
wphase      db 0

; hero
mx          dw START_X          ; position (pixels) and fraction
mxf         db 0
my          dw FEET0            ; y of the feet
myf         db 0
mvx         dw 0                ; speed, 8.8 fixed point, signed
mvy         dw 0
mface       dw 0                ; 0 = right, 1 = left
mground     db 1
mhp         db 1                ; health 1 or 2
mh          dw 16               ; sprite height 16 or 32
minvul      dw 0
mlastvy     dw 0
mprevfeet   dw FEET0
chain       db 0                ; stomp chain counter
mvis        db 1

; score, coins, lives, clock, camera
score       dw 0,0              ; 32 bit: low word, high word
prescore    dw 0,0
bonus       dw 0
coins       db 0
lives       db 3
timeleft    dw 300
clkprev     dw 0
clkacc      dw 0
camx        dw 0
flagy       dw 40
popt        db 0                ; popping coin: frames left, position
popx        dw 0
popy        dw 0

; scratch variables of the drawing routines
dm_first    dw 0
dm_n        dw 0
hs_score    dw 0,0xFFFF         ; HUD values of the last drawn strip
hs_time     dw 0
hs_coins    db 0
hs_lives    db 0
hs_hp       db 0
dm_off      dw 0
ct_lastc    dw 0
ct_lastr    dw 0
tmpc        db 0
numbuf      times 16 db 0
numbuf2     times 16 db 0
tl_buf      times 8 db 0

hudbuf      times 5120 db 0     ; saved HUD strip (320 x 16)

; keyboard: key is down, key was pressed (one flag per scan code)
keys        times 128 db 0
keyhit      times 128 db 0

; entity table: MAXENT records of 16 bytes
enemies     times MAXENT*RECSIZE db 0

; jump table of the state machine
state_table dw st_title, st_playing, st_paused, st_dying, st_lifelost
            dw st_win, st_levelend, st_gameover, st_exit

; stomp chain points (a word table indexed by the chain counter)
stomp_tab   dw 100,200,400,500,800,1000,2000,4000,5000,8000

; tile code -> sprite
tile_spr    dw 0, spr_t_ground, spr_t_brick, spr_t_q, spr_t_q, spr_t_empty
            dw spr_t_ptl, spr_t_ptr, spr_t_pbl, spr_t_pbr, spr_t_stair, spr_coin, spr_t_pole

; scenery: sprite, world x, y, width, height
decor_count equ 10
decor_tab   dw spr_cloud,39,30,53,19
            dw spr_cloud,199,46,53,19
            dw spr_cloud,420,32,53,19
            dw spr_cloud,620,47,53,19
            dw spr_cloud,799,30,53,19
            dw spr_bush,44,139,49,21
            dw spr_bush,330,139,49,21
            dw spr_bush,530,139,49,21
            dw spr_bush,700,139,49,21
            dw spr_castle,928,104,32,56

; texts
txt_score   db 'SCORE',0
txt_coins   db 'COINS',0
txt_world   db 'WORLD',0
txt_time    db 'TIME',0
txt_lives   db 'LIVES',0
txt_health  db 'HEALTH',0
txt_w11     db '1-1',0
txt_world11 db 'WORLD 1-1',0
txt_x       db 'x',0
txt_liveslft db 'LIVES LEFT',0
txt_engine16 db 'E N G I N E',0
txt_arrow   db '>',0
txt_start   db 'START GAME',0
txt_exit    db 'EXIT',0
txt_credit  db 'Maniha Faisal | 25F-0713',0
txt_paused  db 'PAUSED',0
txt_resume  db 'Press P to resume',0
txt_levdone db 'LEVEL COMPLETE!',0
txt_coins2  db 'COINS',0
txt_timeleft db 'TIME LEFT',0
txt_timebonus db 'TIME BONUS',0
txt_final   db 'FINAL SCORE',0
txt_enter   db 'Press ENTER to continue',0
txt_x50     db ' x 50 = ',0
txt_plus    db '+',0
txt_gameover db 'GAME OVER',0
txt_finalscore db 'Final Score:',0
txt_coinstime db 'Coins:        Time:',0
txt_entertitle db 'Press ENTER for the title',0

; ============================================================================
;  LEVEL DATA
; ============================================================================
; ---- level map 60 x 12, one byte per tile (row 0 = HUD strip)
map_orig:
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,3,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,11,11,11,11,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,4,0,0,0,2,3,2,3,2,0,0,0,0,0,0,0,0,0,0,0,0,2,4,2,0,0,0,0,0,0,0,11,11,11,0,0,2,3,2,0,0,0,0,10,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,7,0,0,0,0,0,0,0,0,0,0,0,0,0,0,10,10,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,7,0,11,11,11,0,0,8,9,0,0,0,0,0,0,0,0,0,0,0,0,0,10,10,10,0,0,0,12,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,8,9,0,0,0,0,0,0,8,9,0,0,0,0,0,0,0,0,0,0,0,0,10,10,10,10,0,0,0,10,0,0
  db 1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,0,0,0,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1
map_work: times 720 db 0
enemy_init:   ; type (1 goomba, 2 koopa), tile column; 0 ends the list
  db 1,12
  db 1,19
  db 1,26
  db 1,32
  db 2,39
  db 2,46
  db 1,48
  db 0,0

; ============================================================================
;  ART: palette, sprites, tiles, font (traced from the pictures of the manual)
; ============================================================================
; ---- palette (6-bit R,G,B): colours 0..63, then 64..127 = darker copies for the pause screen
palette:
  db 0,0,0
  db 23,37,63
  db 0,0,0
  db 63,63,63
  db 54,10,0
  db 23,10,0
  db 50,19,3
  db 62,40,16
  db 63,52,37
  db 43,22,6
  db 33,19,0
  db 0,42,0
  db 0,17,0
  db 0,22,61
  db 50,37,19
  db 34,25,13
  db 62,50,1
  db 63,55,23
  db 32,56,25
  db 3,3,17
  db 60,50,15
  db 55,12,5
  db 27,5,0
  db 37,57,37
  db 54,58,63
  db 37,42,50
  db 15,15,15
  db 63,30,30
  db 10,10,10
  db 47,47,47
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 12,20,34
  db 0,0,0
  db 34,34,34
  db 29,5,0
  db 12,5,0
  db 27,10,1
  db 34,22,9
  db 34,28,20
  db 23,12,3
  db 18,10,0
  db 0,23,0
  db 0,9,0
  db 0,12,33
  db 27,20,10
  db 18,13,7
  db 34,27,0
  db 35,30,12
  db 17,30,13
  db 1,1,9
  db 33,27,8
  db 30,6,2
  db 15,2,0
  db 20,31,20
  db 29,31,34
  db 20,23,27
  db 8,8,8
  db 35,16,16
  db 5,5,5
  db 26,26,26
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
  db 0,0,0
spr_sm_stand:   ; 16x16
  db 0,0,0,0,0,4,4,4,4,4,0,0,0,0,0,0
  db 0,0,0,0,4,4,4,4,4,4,4,4,4,0,0,0
  db 0,0,0,0,10,10,10,8,8,10,8,0,0,0,0,0
  db 0,0,0,10,8,10,8,8,8,10,8,8,8,0,0,0
  db 0,0,0,10,8,10,10,8,8,8,10,8,8,8,0,0
  db 0,0,0,10,10,8,8,8,8,10,10,10,10,0,0,0
  db 0,0,0,0,0,8,8,8,8,8,8,8,0,0,0,0
  db 0,0,0,0,4,4,13,4,4,4,0,0,0,0,0,0
  db 0,0,0,4,4,4,13,4,4,13,4,4,4,0,0,0
  db 0,0,4,4,4,4,13,13,13,13,4,4,4,4,0,0
  db 0,0,8,8,4,13,17,13,13,17,13,4,8,8,0,0
  db 0,0,8,8,8,13,13,13,13,13,13,8,8,8,0,0
  db 0,0,0,8,13,13,13,13,13,13,13,13,8,0,0,0
  db 0,0,0,0,13,13,13,0,0,13,13,13,0,0,0,0
  db 0,0,0,10,10,10,0,0,0,0,10,10,10,0,0,0
  db 0,0,10,10,10,10,0,0,0,0,10,10,10,10,0,0
spr_sm_run:   ; 16x16
  db 0,0,0,0,0,4,4,4,4,4,0,0,0,0,0,0
  db 0,0,0,0,4,4,4,4,4,4,4,4,4,0,0,0
  db 0,0,0,0,10,10,10,8,8,10,8,0,0,0,0,0
  db 0,0,0,10,8,10,8,8,8,10,8,8,8,0,0,0
  db 0,0,0,10,8,10,10,8,8,8,10,8,8,8,0,0
  db 0,0,0,10,10,8,8,8,8,10,10,10,10,0,0,0
  db 0,0,0,0,0,8,8,8,8,8,8,8,0,0,0,0
  db 0,0,0,0,4,4,13,4,4,4,0,0,0,0,0,0
  db 0,0,0,4,4,4,13,4,4,13,4,4,4,0,0,0
  db 0,0,4,4,4,4,13,13,13,13,4,4,4,4,0,0
  db 0,0,8,8,4,13,17,13,13,17,13,4,8,8,0,0
  db 0,0,8,8,8,13,13,13,13,13,13,8,8,8,0,0
  db 0,0,0,8,13,13,13,13,13,13,13,13,8,0,0,0
  db 0,0,0,13,13,13,13,0,0,13,13,13,0,0,0,0
  db 0,0,10,10,10,10,0,0,0,0,13,13,13,0,0,0
  db 0,0,10,10,10,0,0,0,0,0,10,10,10,10,0,0
spr_sm_jump:   ; 16x16
  db 0,0,0,0,4,4,4,4,4,0,0,0,0,0,0,0
  db 0,0,0,4,4,4,4,4,4,4,4,4,0,0,0,0
  db 0,0,0,10,10,10,8,8,10,8,0,0,0,0,0,0
  db 0,0,10,8,10,8,8,8,10,8,8,8,0,0,0,0
  db 0,0,10,8,10,10,8,8,8,10,8,8,8,0,0,0
  db 0,0,10,10,8,8,8,8,10,10,10,10,0,0,0,0
  db 0,0,0,0,8,8,8,8,8,8,8,0,0,0,0,0
  db 0,0,0,4,4,13,4,4,4,0,0,0,0,0,0,0
  db 0,0,4,4,4,13,4,4,13,4,4,4,0,0,0,0
  db 0,4,4,4,4,13,13,13,13,4,4,4,4,0,0,0
  db 0,8,8,4,13,17,13,13,17,13,4,8,8,0,0,0
  db 0,8,8,8,13,13,13,13,13,13,8,8,8,0,0,0
  db 0,0,8,13,13,13,13,13,13,13,13,8,0,0,0,0
  db 0,0,13,13,13,0,0,0,0,13,13,13,0,0,0,0
  db 0,10,10,10,10,0,0,0,0,0,13,13,10,10,0,0
  db 0,10,10,10,0,0,0,0,0,0,10,10,10,10,0,0
spr_sp_stand:   ; 16x32
  db 0,0,0,0,10,4,4,4,0,0,0,0,0,0,0,0
  db 0,0,0,0,10,4,4,4,0,0,0,0,0,0,0,0
  db 0,0,0,0,9,4,4,4,14,0,0,0,0,0,0,0
  db 0,0,0,0,4,4,4,4,4,4,14,0,0,0,0,0
  db 0,0,0,0,10,10,8,14,8,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,8,14,8,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,8,14,8,0,0,0,0,0,0,0
  db 0,0,0,10,9,8,8,14,8,8,0,0,0,0,0,0
  db 0,0,0,10,9,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,9,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,9,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,14,8,8,14,10,10,0,0,0,0,0,0
  db 0,0,0,0,8,8,8,8,8,8,0,0,0,0,0,0
  db 0,0,0,0,8,8,8,8,8,8,0,0,0,0,0,0
  db 0,0,0,0,14,0,14,14,8,8,0,0,0,0,0,0
  db 0,0,0,0,4,13,4,4,0,0,0,0,0,0,0,0
  db 0,0,0,4,4,13,4,10,10,4,14,0,0,0,0,0
  db 0,0,0,4,4,13,4,10,10,4,14,0,0,0,0,0
  db 0,0,13,4,4,13,10,13,10,4,4,0,0,0,0,0
  db 0,0,9,4,4,13,13,13,10,4,4,13,0,0,0,0
  db 0,0,8,8,10,8,13,10,13,4,8,0,0,0,0,0
  db 0,0,8,8,10,8,13,10,13,4,8,0,0,0,0,0
  db 0,0,8,8,13,13,13,13,13,7,8,0,0,0,0,0
  db 0,0,8,8,13,13,13,13,13,8,8,0,0,0,0,0
  db 0,0,0,8,13,13,13,13,13,13,0,0,0,0,0,0
  db 0,0,0,8,13,13,13,13,13,13,0,0,0,0,0,0
  db 0,0,0,0,13,13,0,13,13,13,0,0,0,0,0,0
  db 0,0,0,0,13,13,0,0,13,13,0,0,0,0,0,0
  db 0,0,0,10,10,0,0,0,10,10,0,0,0,0,0,0
  db 0,0,0,10,10,0,0,0,10,10,0,0,0,0,0,0
  db 0,0,10,10,10,0,0,0,10,10,10,0,0,0,0,0
  db 0,0,10,10,10,13,0,0,10,10,10,0,0,0,0,0
spr_sp_run:   ; 16x32
  db 0,0,0,0,10,4,4,4,0,0,0,0,0,0,0,0
  db 0,0,0,0,10,4,4,4,0,0,0,0,0,0,0,0
  db 0,0,0,0,9,4,4,4,14,0,0,0,0,0,0,0
  db 0,0,0,0,4,4,4,4,4,4,14,0,0,0,0,0
  db 0,0,0,0,10,10,8,14,8,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,8,14,8,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,8,14,8,0,0,0,0,0,0,0
  db 0,0,0,10,9,8,8,14,8,8,0,0,0,0,0,0
  db 0,0,0,10,9,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,9,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,9,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,14,8,8,14,10,10,0,0,0,0,0,0
  db 0,0,0,0,8,8,8,8,8,8,0,0,0,0,0,0
  db 0,0,0,0,8,8,8,8,8,8,0,0,0,0,0,0
  db 0,0,0,0,14,0,14,14,8,8,0,0,0,0,0,0
  db 0,0,0,0,4,13,4,4,0,0,0,0,0,0,0,0
  db 0,0,0,4,4,13,4,10,10,4,14,0,0,0,0,0
  db 0,0,0,4,4,13,4,10,10,4,14,0,0,0,0,0
  db 0,0,13,4,4,13,10,13,10,4,4,0,0,0,0,0
  db 0,0,9,4,4,13,13,13,10,4,4,13,0,0,0,0
  db 0,0,8,8,10,8,13,10,13,4,8,0,0,0,0,0
  db 0,0,8,8,10,8,13,10,13,4,8,0,0,0,0,0
  db 0,0,8,8,13,13,13,13,13,7,8,0,0,0,0,0
  db 0,0,8,8,13,13,13,13,13,8,8,0,0,0,0,0
  db 0,0,0,8,13,13,13,13,13,13,0,0,0,0,0,0
  db 0,0,0,8,13,13,13,13,13,13,0,0,0,0,0,0
  db 0,0,0,0,0,13,13,13,13,0,0,0,0,0,0,0
  db 0,0,0,0,0,13,13,13,13,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,0,10,10,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,0,10,10,0,0,0,0,0,0,0
  db 0,0,0,10,10,10,0,10,10,10,0,0,0,0,0,0
  db 0,0,0,10,10,10,13,10,10,10,0,0,0,0,0,0
spr_sp_jump:   ; 16x32
  db 0,0,0,0,14,4,4,4,14,0,0,0,0,0,0,0
  db 0,0,0,0,14,4,4,4,14,0,0,0,0,0,0,0
  db 0,0,0,0,10,4,4,4,10,0,0,0,0,0,0,0
  db 0,0,0,13,4,4,4,4,4,4,10,0,0,0,0,0
  db 0,0,0,0,10,10,8,8,8,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,8,8,8,0,0,0,0,0,0,0
  db 0,0,0,0,10,10,8,8,8,0,0,0,0,0,0,0
  db 0,0,0,10,8,8,8,8,8,8,8,0,0,0,0,0
  db 0,0,0,10,8,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,8,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,14,10,8,8,10,8,8,0,0,0,0,0
  db 0,0,0,10,9,8,8,8,10,10,10,0,0,0,0,0
  db 0,0,0,0,0,8,8,8,8,8,0,0,0,0,0,0
  db 0,0,0,0,0,8,8,8,8,8,0,0,0,0,0,0
  db 0,0,0,0,9,14,14,14,8,8,0,0,0,0,0,0
  db 0,0,0,13,4,13,4,4,14,0,0,0,0,0,0,0
  db 0,0,0,4,4,13,4,9,10,4,10,0,0,0,0,0
  db 0,0,0,4,4,13,4,9,10,4,10,0,0,0,0,0
  db 0,0,13,4,4,13,10,13,10,4,4,0,0,0,0,0
  db 0,0,10,4,4,13,13,13,10,4,4,0,0,0,0,0
  db 0,0,8,8,10,8,13,13,13,4,8,0,0,0,0,0
  db 0,0,8,8,10,8,13,13,13,4,8,0,0,0,0,0
  db 0,0,8,8,14,13,13,13,13,7,8,0,0,0,0,0
  db 0,0,8,8,8,13,13,13,13,8,8,0,0,0,0,0
  db 0,0,0,8,13,13,13,13,13,13,8,0,0,0,0,0
  db 0,0,0,8,13,13,13,13,13,13,8,0,0,0,0,0
  db 0,0,0,13,13,13,0,0,13,13,0,0,0,0,0,0
  db 0,0,0,13,13,0,0,0,13,13,13,0,0,0,0,0
  db 0,0,10,10,10,0,0,0,0,13,13,10,0,0,0,0
  db 0,0,10,10,10,0,0,0,0,13,13,10,0,0,0,0
  db 0,0,10,10,10,0,0,0,0,10,10,10,0,0,0,0
  db 0,0,10,10,10,0,0,0,0,10,10,10,0,0,0,0
spr_goomba:   ; 16x16
  db 0,0,0,0,0,0,2,2,2,2,0,0,0,0,0,0
  db 0,0,0,0,2,2,9,9,9,9,2,2,0,0,0,0
  db 0,0,0,2,9,9,9,9,9,9,9,9,2,0,0,0
  db 0,0,2,9,9,9,9,9,9,9,9,9,9,2,0,0
  db 0,2,9,9,3,3,9,9,9,9,3,3,9,9,2,0
  db 0,9,9,9,3,2,9,9,9,9,2,3,9,9,9,0
  db 0,9,9,9,3,2,9,9,9,9,2,3,9,9,9,0
  db 9,9,9,9,3,3,9,9,9,9,3,3,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 0,9,9,9,9,9,9,9,9,9,9,9,9,9,9,0
  db 0,0,0,8,8,8,8,8,8,8,8,8,8,0,0,0
  db 0,0,8,8,8,3,3,3,3,3,3,8,8,8,0,0
  db 0,0,2,2,2,8,8,8,8,8,8,2,2,2,0,0
  db 0,2,2,2,2,2,0,0,0,0,2,2,2,2,2,0
  db 0,2,2,2,2,2,0,0,0,0,2,2,2,2,2,0
  db 0,0,2,2,2,0,0,0,0,0,0,2,2,2,0,0
spr_goomba_flat:   ; 16x16
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,2,10,10,10,10,10,10,2,0,0,0,0
  db 0,0,2,10,10,3,2,10,10,2,3,10,10,2,0,0
  db 0,10,10,10,10,10,10,10,10,10,10,10,10,10,10,0
  db 0,0,8,8,8,8,8,8,8,8,8,8,8,8,0,0
  db 0,0,2,2,2,2,0,0,0,0,2,2,2,2,0,0
spr_koopa:   ; 16x16
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,17,17,17,0,0,0,0,0,0,0
  db 0,0,0,0,0,17,17,17,17,17,0,0,0,0,0,0
  db 0,0,0,0,0,17,3,2,17,17,0,0,0,0,0,0
  db 0,0,0,0,0,17,17,17,17,17,0,0,0,0,0,0
  db 0,0,0,0,0,0,17,17,17,0,0,0,0,0,0,0
  db 0,0,0,0,11,11,11,11,11,11,11,0,0,0,0,0
  db 0,0,0,11,11,18,18,11,11,18,18,11,11,0,0,0
  db 0,0,11,11,18,18,18,11,11,18,18,18,11,11,0,0
  db 0,0,11,11,11,18,18,11,11,11,18,18,11,11,0,0
  db 0,0,11,11,11,11,11,11,11,11,11,11,11,11,0,0
  db 0,0,3,3,11,11,11,11,11,11,11,11,3,3,0,0
  db 0,0,0,3,3,3,3,3,3,3,3,3,3,0,0,0
  db 0,0,0,17,17,0,17,17,17,17,0,17,17,0,0,0
  db 0,0,17,17,17,0,17,17,17,17,0,17,17,17,0,0
spr_shell:   ; 16x16
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,11,11,11,11,11,11,11,0,0,0,0,0
  db 0,0,0,11,11,18,18,11,11,18,18,11,11,0,0,0
  db 0,0,11,11,18,18,18,11,11,18,18,18,11,11,0,0
  db 0,0,11,11,11,18,18,11,11,11,18,18,11,11,0,0
  db 0,0,11,11,11,11,11,11,11,11,11,11,11,11,0,0
  db 0,0,3,3,11,11,11,11,11,11,11,11,3,3,0,0
  db 0,3,3,3,3,3,3,3,3,3,3,3,3,3,3,0
  db 0,3,3,2,3,3,3,3,3,3,3,3,2,3,3,0
  db 0,0,3,3,3,3,3,3,3,3,3,3,3,3,0,0
  db 0,0,0,3,3,3,3,3,3,3,3,3,3,0,0,0
spr_mushroom:   ; 16x16
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,9,4,4,4,0,0,0,0,0,0
  db 0,0,0,0,4,4,3,3,3,3,4,4,0,0,0,0
  db 0,0,0,4,3,3,3,3,3,3,3,3,4,0,0,0
  db 0,0,4,4,3,3,3,4,4,3,3,3,4,4,0,0
  db 0,8,4,4,3,3,9,4,4,4,3,3,4,4,4,0
  db 0,4,4,4,4,4,4,4,4,4,4,4,4,4,4,0
  db 4,4,3,3,4,4,4,4,4,4,4,4,3,3,4,4
  db 4,3,3,3,3,4,4,4,4,4,4,3,3,3,3,4
  db 4,3,3,3,3,4,4,4,4,4,4,3,3,3,3,4
  db 4,4,3,3,4,4,4,4,4,4,4,4,3,3,4,4
  db 0,8,8,8,8,8,8,8,8,8,8,8,8,8,8,0
  db 0,0,8,8,2,8,8,8,8,8,8,2,8,8,0,0
  db 0,0,8,8,2,8,8,8,8,8,8,2,8,8,0,0
  db 0,0,0,8,8,8,8,8,8,8,8,8,8,0,0,0
spr_coin:   ; 16x16
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,16,16,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,16,16,16,16,0,0,0,0,0,0
  db 0,0,0,0,0,16,16,16,16,16,16,0,0,0,0,0
  db 0,0,0,0,0,16,16,8,8,16,16,0,0,0,0,0
  db 0,0,0,0,16,16,16,8,8,16,16,16,0,0,0,0
  db 0,0,0,0,16,16,16,8,8,16,16,16,0,0,0,0
  db 0,0,0,0,16,16,16,8,8,16,16,16,0,0,0,0
  db 0,0,0,0,16,16,16,8,8,16,16,16,0,0,0,0
  db 0,0,0,0,16,16,16,8,8,16,16,16,0,0,0,0
  db 0,0,0,0,16,16,16,8,8,16,16,16,0,0,0,0
  db 0,0,0,0,0,16,16,8,8,16,16,0,0,0,0,0
  db 0,0,0,0,0,16,16,16,16,16,16,0,0,0,0,0
  db 0,0,0,0,0,0,16,16,16,16,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,16,16,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
spr_t_ground:   ; 16x16
  db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11
  db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11
  db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11
  db 11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11
  db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,10,9,9,9,9,9,9,10,9,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,9,9,10,9,9,9,9,9,9,10,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 9,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
  db 15,9,9,9,9,9,9,9,9,9,9,9,9,9,9,9
spr_t_brick:   ; 16x16
  db 2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2
  db 8,7,7,7,7,7,7,2,6,6,6,6,6,6,6,6
  db 9,6,6,6,6,6,6,2,6,6,6,6,6,6,6,6
  db 9,6,6,6,6,6,6,2,6,6,6,6,6,6,6,6
  db 9,6,6,6,6,6,6,2,6,6,6,6,6,6,6,6
  db 6,6,6,6,6,6,6,2,6,6,6,6,6,6,6,6
  db 9,6,6,6,6,6,6,2,6,6,6,6,6,6,6,6
  db 2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2
  db 9,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 9,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 9,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 9,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 9,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 6,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 9,6,6,2,6,6,6,6,6,6,6,2,6,6,6,6
  db 2,2,2,2,2,2,2,2,2,2,2,2,2,2,2,2
spr_t_q:   ; 16x16
  db 5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5
  db 5,7,7,7,7,7,7,7,7,7,7,7,7,7,7,5
  db 5,7,5,7,7,7,7,7,7,7,7,7,7,5,7,5
  db 5,7,7,7,7,7,3,3,3,3,7,7,7,7,7,5
  db 5,7,7,7,7,3,3,7,7,3,3,7,7,7,7,5
  db 5,7,7,7,7,7,7,7,7,3,3,7,7,7,7,5
  db 5,7,7,7,7,7,7,7,3,3,7,7,7,7,7,5
  db 5,7,7,7,7,7,7,3,3,7,7,7,7,7,7,5
  db 5,7,7,7,7,7,7,7,7,7,7,7,7,7,7,5
  db 5,7,7,7,7,7,7,3,3,7,7,7,7,7,7,5
  db 5,7,7,7,7,7,7,3,3,7,7,7,7,7,7,5
  db 5,7,7,7,7,7,7,7,7,7,7,7,7,7,7,5
  db 5,7,7,7,7,7,7,7,7,7,7,7,7,7,7,5
  db 5,7,5,7,7,7,7,7,7,7,7,7,7,5,7,5
  db 5,7,7,7,7,7,7,7,7,7,7,7,7,7,7,5
  db 5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5
spr_t_empty:   ; 16x16
  db 5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,5,15,15,15,15,15,15,15,15,15,15,5,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,15,5,15,15,15,15,15,15,15,15,15,15,5,15,5
  db 5,15,15,15,15,15,15,15,15,15,15,15,15,15,15,5
  db 5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5
spr_t_stair:   ; 16x16
  db 8,8,8,8,8,8,8,8,8,8,8,8,8,8,8,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 8,14,14,14,14,14,14,14,14,14,14,14,14,14,14,5
  db 5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5
spr_t_ptl:   ; 16x16
  db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,11,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12
spr_t_ptr:   ; 16x16
  db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,12
  db 12,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12
spr_t_pbl:   ; 16x16
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
  db 1,12,11,18,18,18,11,11,11,11,11,11,11,11,11,11
spr_t_pbr:   ; 16x16
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
  db 11,11,11,11,11,11,11,11,11,11,11,12,12,12,11,1
spr_t_pole:   ; 16x16
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
spr_t_poletop:   ; 16x16
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,12,11,11,12,1,1,1,1,1,1
  db 1,1,1,1,1,12,11,11,11,11,12,1,1,1,1,1
  db 1,1,1,1,1,12,11,11,11,11,12,1,1,1,1,1
  db 1,1,1,1,1,12,11,11,11,11,12,1,1,1,1,1
  db 1,1,1,1,1,1,12,11,11,12,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
  db 1,1,1,1,1,1,1,12,12,1,1,1,1,1,1,1
spr_cloth:   ; 8x8
  db 0,0,0,3,3,3,3,3
  db 0,0,3,3,3,3,3,3
  db 0,3,3,3,3,3,3,3
  db 3,3,3,3,3,3,3,3
  db 3,3,3,3,3,3,3,3
  db 0,3,3,3,3,3,3,3
  db 0,0,3,3,3,3,3,3
  db 0,0,0,3,3,3,3,3
spr_heart_f:   ; 8x8
  db 0,0,4,4,0,4,4,0
  db 0,4,4,4,4,4,4,4
  db 4,4,4,4,4,4,4,4
  db 4,4,4,4,4,4,4,4
  db 0,4,4,4,4,4,4,0
  db 0,0,4,4,4,4,0,0
  db 0,0,0,4,4,0,0,0
  db 0,0,0,0,0,0,0,0
spr_heart_e:   ; 8x8
  db 0,0,26,26,0,26,26,0
  db 0,26,26,26,26,26,26,26
  db 26,26,26,26,26,26,26,26
  db 26,26,26,26,26,26,26,26
  db 0,26,26,26,26,26,26,0
  db 0,0,26,26,26,26,0,0
  db 0,0,0,26,26,0,0,0
  db 0,0,0,0,0,0,0,0
spr_debris:   ; 6x6
  db 0,0,6,6,0,0
  db 0,6,6,6,5,0
  db 6,6,6,6,5,5
  db 6,6,6,6,5,5
  db 0,6,6,5,5,0
  db 0,0,5,5,0,0
spr_cloud:   ; 53x19, runs
  db 2,16,6,3,3,3,3,3,3,27,6,3,3,3,3,3,3
  db 2,14,10,3,3,3,3,3,3,3,3,3,3,26,8,3,3,3,3,3,3,3,3
  db 1,13,27,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,12,30,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,11,32,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,7,40,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,6,42,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,5,44,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,4,46,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,3,48,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,3,48,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,3,48,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,3,48,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,3,48,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,3,48,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 1,4,46,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 2,5,26,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,32,17,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 2,6,24,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,3,34,14,3,3,3,3,3,3,3,3,3,3,3,3,3,3
  db 3,7,13,3,3,3,3,3,3,3,3,3,3,3,3,3,24,4,3,3,3,3,41,6,3,3,3,3,3,3
spr_bush:   ; 49x21, runs
  db 1,20,6,12,12,12,12,12,12
  db 1,18,10,12,12,11,11,11,11,11,11,12,12
  db 1,16,14,12,12,11,11,11,11,11,11,11,11,11,11,12,12
  db 1,15,16,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,15,16,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,14,18,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,14,18,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 2,13,20,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12,34,8,12,12,12,12,12,12,12,12
  db 1,13,30,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12,11,11,11,11,11,11,11,11,12
  db 2,6,6,12,12,12,12,12,12,13,31,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,4,41,12,12,11,11,11,11,11,11,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,4,41,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,3,42,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,3,42,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,3,42,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,3,42,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,3,42,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,3,42,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 1,4,40,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12,11,11,11,11,11,11,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 3,4,15,12,12,11,11,11,11,11,11,11,11,11,11,11,11,12,20,6,12,12,12,12,12,12,27,16,12,11,11,11,11,11,11,11,11,11,11,11,11,11,11,12
  db 2,6,12,12,12,12,12,12,12,12,12,12,12,12,12,27,15,12,12,12,12,12,12,12,12,12,12,12,12,12,12,12
spr_castle:   ; 32x56, runs
  db 4,1,5,22,22,22,22,22,9,5,22,22,22,22,22,17,5,22,22,22,22,22,25,5,22,22,22,22,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 4,1,5,22,6,6,6,22,9,5,22,6,6,6,22,17,5,22,6,6,6,22,25,5,22,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,2,2,2,2,2,2,2,2,2,2,2,2,2,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,2,2,2,2,2,2,2,2,2,2,2,2,2,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,2,2,2,2,2,2,2,2,2,2,2,2,2,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,22,22,22,22,22,22,22,22,2,2,2,2,2,2,2,2,2,2,2,2,2,22,22,22,22,22,22,22,22,22,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
  db 1,0,32,22,6,6,6,6,6,6,6,6,2,2,2,2,2,2,2,2,2,2,2,2,2,6,6,6,6,6,6,6,6,6,22
spr_title:   ; 200x26
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,22,0,0,0,22,22,22,22,22,22,0,0,0,0,22,22,22,22,22,22,0,0,22,22,22,22,22,22,22,22,22,22,22,22,0,0,0,0,22,22,22,22,22,22,22,22,22,22,22,22,22,0,0,22,22,22,22,22,22,22,22,22,22,22,22,0,0,0,0,0,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,0,0,0,0,22,22,22,22,22,22,22,22,0,0,0,0,0,0,22,22,22,22,22,22,22,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,22,22,0,0,0,0,0,22,22,22,22,22,22,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,21,21,21,21,21,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,22,22,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,22,0,0,0,0,22,21,21,21,21,21,21,22,0,0,0,0,0,22,22,21,21,21,21,21,22,22,0,0,0,0,0,22,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,22,21,21,21,21,22,0,0,0,0,22,22,22,21,21,21,21,21,21,21,22,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,21,21,21,21,21,21,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,21,22,22,0,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,22,0,0,0,22,22,21,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,22,21,21,21,21,22,0,0,0,22,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,22,22,21,21,21,22,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,22,22,22,21,21,21,21,21,22,0,22,21,21,21,21,22,22,22,22,22,22,22,22,0,0,22,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,22,22,0,0,22,21,21,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,0,22,22,21,21,21,21,21,22,22,22,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,22,22,22,21,22,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,22,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,22,0,0,0,0,22,22,21,21,21,21,21,21,21,22,22,0,0,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,22,22,0,22,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,22,22,0,0,0,0,22,22,22,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,22,22,22,22,21,21,21,21,21,21,21,22,0,0,0,0,22,21,21,21,21,21,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,22,0,0,0,22,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,22,22,22,0,0,0,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,21,22,22,21,21,21,21,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,21,22,22,22,0,0,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,22,22,21,21,21,21,22,0,22,21,21,21,21,22,22,22,22,22,22,22,22,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,21,21,21,22,22,21,21,21,22,21,21,21,21,22,0,0,0,22,22,21,21,21,21,22,21,21,21,21,22,22,0,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,21,21,21,22,22,22,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,22,22,22,21,21,21,21,21,22,0,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,21,21,21,21,21,21,21,21,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,22,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,22,0,0,0,0,0,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,21,22,22,0,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,21,21,21,21,21,21,22,22,21,21,21,21,22,0,0,22,22,21,21,21,21,22,0,22,21,21,21,21,22,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,22,0,0,0,0,0,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,22,22,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,22,22,22,0,0,22,21,21,21,21,22,22,22,22,22,22,22,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,21,21,21,21,21,21,22,22,21,21,21,21,22,0,0,22,21,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,22,22,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,22,22,22,22,22,22,22,0,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,22,22,22,21,21,21,21,22,0,0,22,21,21,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,22,22,22,21,21,21,21,21,22,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,22,0,0,0,0,22,22,21,21,21,21,22,0,0,22,21,21,21,21,22,22,0,0,22,22,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,22,22,21,21,21,21,21,21,21,21,21,21,21,21,21,22,22,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,22,0,0,22,21,21,21,21,22,0,22,22,21,21,21,21,22,22,0,0,0,22,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,22,22,22,0,0,22,22,21,21,21,21,22,0,0,22,21,21,21,21,21,22,0,22,22,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,22,21,21,21,21,22,22,22,22,22,22,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,22,21,21,21,21,21,22,22,0,22,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,22,22,22,22,21,21,21,21,21,22,0,0,22,22,21,21,21,21,22,22,22,21,21,21,21,21,22,22,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,22,22,22,22,22,22,0,0,22,21,21,21,21,22,0,0,22,22,21,21,21,21,22,22,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,22,22,22,22,22,22,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,22,22,21,21,21,21,22,22,0,22,21,21,21,21,22,0,0,22,22,21,21,21,21,21,22,22,22,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,22,22,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,22,21,21,21,21,21,22,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,22,0,0,0,0,0,22,21,21,21,21,22,22,22,21,21,21,21,22,0,0,0,22,21,21,21,21,21,22,0,22,21,21,21,21,22,0,0,0,22,22,21,21,21,21,21,21,21,21,21,21,21,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,21,21,21,21,21,21,21,21,22,22,22,0,0,0,0,0,22,22,21,21,21,21,21,21,21,21,22,22,0,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,0,0,22,21,21,21,21,21,21,21,21,21,21,21,22,0,0,22,21,21,21,21,22,0,0,0,22,22,21,21,21,21,22,0,0,0,0,0,0,0,0,22,21,21,21,21,22,0,0,0,0,0,0,0,0,22,21,21,21,21,22,22,21,21,21,21,22,22,0,0,0,0,0,22,22,21,21,21,21,22,22,21,21,21,21,22,0,0,0,22,22,21,21,21,21,22,0,22,21,21,21,21,22,0,0,0,0,22,22,22,21,21,21,21,21,21,21,22,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,0,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,0,0,0,0,0,22,22,22,22,22,22,0,0,0,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,22,22,22,0,0,22,22,22,22,22,22,0,0,0,0,22,22,22,22,22,22,0,0,0,0,0,0,0,0,22,22,22,22,22,22,0,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,22,22,0,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,22,22,22,0,0,0,0,22,22,22,22,22,22,0,22,22,22,22,22,22,0,0,0,0,0,0,22,22,22,22,22,22,22,22,22,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
  db 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
font:
  db 0,0,0,0,0,0,0,0
  db 0,16,16,16,16,16,0,16
  db 0,40,40,0,0,0,0,0
  db 0,20,20,126,40,124,40,120
  db 0,16,56,48,56,28,28,56
  db 0,112,80,116,16,44,28,12
  db 0,56,32,48,48,124,108,60
  db 0,16,16,0,0,0,0,0
  db 8,16,16,16,16,16,16,8
  db 48,16,24,24,24,24,16,48
  db 0,16,60,60,16,0,0,0
  db 0,0,0,16,16,124,16,16
  db 0,0,0,0,0,0,24,16
  db 0,0,0,0,0,56,0,0
  db 0,0,0,0,0,0,24,24
  db 0,4,8,8,16,16,32,32
  db 0,56,44,44,124,44,44,56
  db 0,56,24,24,24,24,24,60
  db 0,56,12,12,8,16,32,124
  db 0,56,12,12,24,12,12,120
  db 0,24,24,40,40,124,8,8
  db 0,60,32,32,56,12,12,56
  db 0,28,32,32,120,44,44,56
  db 0,124,12,8,24,24,16,48
  db 0,56,44,44,56,44,44,56
  db 0,56,108,108,60,12,12,56
  db 0,0,0,24,24,0,24,24
  db 0,0,0,24,24,0,24,16
  db 0,0,0,4,56,96,56,4
  db 0,0,0,0,124,0,124,0
  db 0,0,0,96,56,12,56,96
  db 0,56,44,12,24,16,0,16
  db 0,0,56,36,92,84,84,92
  db 0,24,56,56,40,60,100,100
  db 0,120,108,108,120,108,100,124
  db 0,24,52,32,32,32,52,24
  db 0,56,44,44,36,44,44,56
  db 0,60,32,32,60,32,32,60
  db 0,60,32,32,60,32,32,32
  db 0,24,52,32,96,44,52,28
  db 0,44,44,44,60,44,44,44
  db 0,60,16,16,16,16,16,60
  db 0,60,12,12,12,12,8,56
  db 0,108,104,120,120,104,108,100
  db 0,32,32,32,32,32,32,60
  db 0,108,108,124,124,124,100,100
  db 0,100,116,116,124,124,108,108
  db 0,56,44,100,100,100,44,56
  db 0,56,44,44,56,32,32,32
  db 0,56,44,100,100,100,44,56
  db 0,120,108,108,120,104,108,100
  db 0,56,36,32,56,12,12,56
  db 0,124,16,16,16,16,16,16
  db 0,100,100,100,100,100,44,56
  db 0,100,108,44,40,56,56,24
  db 0,68,68,84,124,124,44,44
  db 0,100,44,56,24,56,44,100
  db 0,100,44,56,24,16,16,16
  db 0,60,12,24,24,48,32,124
  db 24,16,16,16,16,16,16,24
  db 0,32,32,16,16,8,8,4
  db 56,24,24,24,24,24,24,56
  db 0,24,44,0,0,0,0,0
  db 0,0,0,0,0,0,0,0
  db 48,16,0,0,0,0,0,0
  db 0,0,0,56,12,60,108,60
  db 32,32,32,56,44,36,44,56
  db 0,0,0,28,48,32,48,28
  db 12,12,12,60,108,108,108,60
  db 0,0,0,56,44,124,96,60
  db 28,16,16,60,16,16,16,16
  db 0,0,0,60,108,108,108,60
  db 32,32,32,56,44,44,44,44
  db 24,24,0,56,24,24,24,60
  db 24,24,0,56,24,24,24,24
  db 32,32,32,44,56,56,40,44
  db 112,16,16,16,16,16,16,28
  db 0,0,0,124,116,116,116,116
  db 0,0,0,56,44,44,44,44
  db 0,0,0,56,44,100,44,56
  db 0,0,0,56,44,36,44,56
  db 0,0,0,60,108,108,108,60
  db 0,0,0,60,48,48,48,48
  db 0,0,0,56,48,56,12,56
  db 0,0,16,124,16,16,16,28
  db 0,0,0,44,44,44,44,60
  db 0,0,0,100,44,40,56,24
  db 0,0,0,68,84,124,60,44
  db 0,0,0,44,56,24,56,108
  db 0,0,0,100,44,56,56,24
  db 0,0,0,60,8,24,48,60
  db 28,24,16,16,48,16,24,28
  db 16,16,16,16,16,16,16,16
  db 48,16,16,24,28,24,16,48
  db 0,0,0,0,52,12,0,0
