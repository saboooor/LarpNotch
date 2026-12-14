#!/usr/bin/env python3
"""List direct methods and type encodings in this helper process only."""
import ctypes as c
import re

ptr, string, count = c.c_void_p, c.c_char_p, c.c_uint
objc = c.CDLL('/usr/lib/libobjc.A.dylib')

def bind(name, result, *args):
    f = getattr(objc, name)
    f.restype, f.argtypes = result, args
    return f

get_class = bind('objc_getClass', ptr, string)
copy_methods = bind('class_copyMethodList', c.POINTER(ptr), ptr, c.POINTER(count))
get_selector = bind('method_getName', ptr, ptr)
get_name = bind('sel_getName', string, ptr)
encoding = bind('method_getTypeEncoding', string, ptr)
get_image = bind('class_getImageName', string, ptr)
free = c.CDLL(None).free
free.argtypes, free.restype = [ptr], None

def inspect(image, name, pattern):
    library = c.CDLL(image)
    cls = get_class(name.encode())
    if not cls:
        raise RuntimeError(name)
    print(get_image(cls).decode())
    n = count()
    methods = copy_methods(cls, c.byref(n))
    try:
        for method in methods[:n.value]:
            sel = get_name(get_selector(method)).decode()
            if re.search(pattern, sel, re.I):
                print(f'-[{name} {sel}]', encoding(method).decode())
    finally:
        free(methods)

inspect('/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit',
        'NSScreen', 'notch|auxiliary|safearea|cutout|aperture|island|oled|hud|obstruction|pill')
inspect('/System/Library/PrivateFrameworks/MenuBarClient.framework/Versions/A/MenuBarClient',
        'MBCenterHUDPrimaryTakeoverDisplayConfigurationXPC', '.*')
