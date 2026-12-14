_ControlCenterDeviceSupportsCenterHUD:
0x20B67D894   adrp     x8, 417167           ; 0x27140c000
0x20B67D898   ldr      x8, [x8, #0xd68]     ; _ControlCenterDeviceSupportsCenterHUD.onceToken
0x20B67D89C   cmn      x8, #0x1             
0x20B67D8A0   b.ne     0x20b67d8b0          
0x20B67D8A4   adrp     x8, 417167           ; 0x27140c000
0x20B67D8A8   ldrb     w0, [x8, #0xd70]     
0x20B67D8AC   ret                           
0x20B67D8B0   pacibsp                       
0x20B67D8B4   stp      x29, x30, [sp, #-0x10]! 
0x20B67D8B8   mov      x29, sp              
0x20B67D8BC   adrp     x0, 417167           ; 0x27140c000
0x20B67D8C0   add      x0, x0, #0xd68       ; _ControlCenterDeviceSupportsCenterHUD.onceToken
0x20B67D8C4   adrp     x1, 388614           ; 0x26a483000
0x20B67D8C8   add      x1, x1, #0x830       ; ___block_literal_global
0x20B67D8CC   bl       0x21019b020          
0x20B67D8D0   ldp      x29, x30, [sp], #0x10 
0x20B67D8D4   autibsp                       
0x20B67D8D8   b        0x20b67d8a4          
___ControlCenterDeviceSupportsCenterHUD_block_invoke:
0x20B67D8DC   pacibsp                       
0x20B67D8E0   sub      sp, sp, #0xb0        
0x20B67D8E4   stp      x29, x30, [sp, #0xa0] 
0x20B67D8E8   add      x29, sp, #0xa0       
0x20B67D8EC   adrp     x8, 379693           ; 0x2681aa000
0x20B67D8F0   ldr      x8, [x8, #0x628]     
0x20B67D8F4   ldr      x8, [x8]             
0x20B67D8F8   stur     x8, [x29, #-0x8]     
0x20B67D8FC   adrp     x0, 388623           ; 0x26a48c000
0x20B67D900   add      x0, x0, #0x210       
0x20B67D904   bl       0x21019ab90          
0x20B67D908   tbz      w0, #0x0, 0x20b67d914 
0x20B67D90C   mov      w0, #0x1             
0x20B67D910   b        0x20b67d9a0          
0x20B67D914   mov      w8, #0x902f          
0x20B67D918   movk     w8, #0xd951, lsl #16 
0x20B67D91C   stur     w8, [x29, #-0x10]    
0x20B67D920   adrp     x8, 155              ; 0x20b718000
0x20B67D924   add      x8, x8, #0x3f8       
0x20B67D928   ldr      q0, [x8]             
0x20B67D92C   stur     q0, [x29, #-0x20]    
0x20B67D930   mov      w8, #0x7f65          
0x20B67D934   movk     w8, #0xe51d, lsl #16 
0x20B67D938   stur     w8, [x29, #-0x30]    
0x20B67D93C   adrp     x8, 155              ; 0x20b718000
0x20B67D940   add      x8, x8, #0x40c       
0x20B67D944   ldr      q0, [x8]             
0x20B67D948   stur     q0, [x29, #-0x40]    
0x20B67D94C   mov      w8, #0x383a          
0x20B67D950   movk     w8, #0x30df, lsl #16 
0x20B67D954   str      w8, [sp, #0x50]      
0x20B67D958   adrp     x8, 155              ; 0x20b718000
0x20B67D95C   add      x8, x8, #0x420       
0x20B67D960   ldr      q0, [x8]             
0x20B67D964   str      q0, [sp, #0x40]      
0x20B67D968   mov      w8, #0x3468          
0x20B67D96C   movk     w8, #0x29f, lsl #16  
0x20B67D970   str      w8, [sp, #0x30]      
0x20B67D974   adrp     x8, 155              ; 0x20b718000
0x20B67D978   add      x8, x8, #0x434       
0x20B67D97C   ldr      q0, [x8]             
0x20B67D980   str      q0, [sp, #0x20]      
0x20B67D984   add      x8, sp, #0x20        
0x20B67D988   stp      x8, xzr, [sp, #0x10] 
0x20B67D98C   add      x8, sp, #0x40        
0x20B67D990   sub      x9, x29, #0x40       
0x20B67D994   stp      x9, x8, [sp]         
0x20B67D998   sub      x0, x29, #0x20       
0x20B67D99C   bl       0x2101c37b0          
0x20B67D9A0   adrp     x8, 417167           ; 0x27140c000
0x20B67D9A4   strb     w0, [x8, #0xd70]     
0x20B67D9A8   ldur     x8, [x29, #-0x8]     
0x20B67D9AC   adrp     x9, 379693           ; 0x2681aa000
0x20B67D9B0   ldr      x9, [x9, #0x628]     
0x20B67D9B4   ldr      x9, [x9]             
0x20B67D9B8   cmp      x9, x8               
0x20B67D9BC   b.ne     0x20b67d9cc          
0x20B67D9C0   ldp      x29, x30, [sp, #0xa0] 
0x20B67D9C4   add      sp, sp, #0xb0        
0x20B67D9C8   retab                         
