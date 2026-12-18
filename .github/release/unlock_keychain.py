"""암호를 프로세스 인자에 노출하지 않고 macOS 서명 키체인을 연다."""

import ctypes
import os
import sys


def unlock(path: str, password: str) -> None:
    security = ctypes.CDLL("/System/Library/Frameworks/Security.framework/Security")
    foundation = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    security.SecKeychainOpen.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_void_p)]
    security.SecKeychainOpen.restype = ctypes.c_int32
    security.SecKeychainUnlock.argtypes = [ctypes.c_void_p, ctypes.c_uint32, ctypes.c_char_p, ctypes.c_bool]
    security.SecKeychainUnlock.restype = ctypes.c_int32
    foundation.CFRelease.argtypes = [ctypes.c_void_p]
    foundation.CFRelease.restype = None
    keychain = ctypes.c_void_p()
    status = security.SecKeychainOpen(os.fsencode(path), ctypes.byref(keychain))
    if status:
        raise ValueError(f"Cannot open signing keychain (OSStatus {status})")
    try:
        encoded = password.encode("utf-8")
        status = security.SecKeychainUnlock(keychain, len(encoded), encoded, True)
        if status:
            raise ValueError(f"Cannot unlock signing keychain (OSStatus {status})")
    finally:
        foundation.CFRelease(keychain)


if __name__ == "__main__":
    try:
        unlock(sys.argv[1], os.environ["CI_KEYCHAIN_PASSWORD"])
    except Exception as error:
        # 인증 자료가 포함될 수 있는 임의 예외와 traceback은 기록하지 않는다.
        detail = str(error) if type(error) is ValueError else type(error).__name__
        print(f"Keychain unlock failed: {detail}", file=sys.stderr)
        sys.exit(1)
