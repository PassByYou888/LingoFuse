module Main (main) where

import Control.Monad
import System.Exit (exitFailure)
import Data.IORef
import Data.Int (Int64, Int32)
import Foreign.Ptr (nullPtr)
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as BC
import LingoFuse

main :: IO ()
main = do
    passed <- newIORef (0 :: Int)
    failed <- newIORef (0 :: Int)
    let check cond name = do
            if cond then putStrLn ("[PASS] " ++ name) >> modifyIORef' passed (+1)
                    else putStrLn ("[FAIL] " ++ name) >> modifyIORef' failed (+1)
    let checkM act name = act >>= \b -> check b name
    putStrLn "=== LingoFuse Haskell binding -- unit tests ==="
    okLoad <- loadRuntime "X:\\LingoFuse\\Binary\\LingoFuse64.dll"
    err <- lastError
    check okLoad ("runtime loads (" ++ err ++ ")")
    check (not (null bridgeVersion)) "bridge version reported"
    ld <- isLoaded
    check ld "is_loaded is true"

    -- typed handle round trip
    h <- newDataHandle "types"
    checkM (writeI8 h (-8)) "write i8"
    checkM (writeU8 h 254) "write u8"
    checkM (writeI16 h (-12345)) "write i16"
    checkM (writeU16 h 43981) "write u16"
    checkM (writeI32 h (-123456789)) "write i32"
    checkM (writeU32 h 3735928559) "write u32"
    checkM (writeI64 h (-123456789012345)) "write i64"
    checkM (writeU64 h 81985529216486895) "write u64"
    checkM (writeF32 h 2.75) "write f32"
    checkM (writeF64 h 3.141592653589793) "write f64"
    let text = "hello-中文-lf"
    checkM (writeString h text) "write string"
    let uid = BS.pack [1..32]
    checkM (writeUid h uid) "write uid"
    let expected = 1 + 1 + 2 + 2 + 4 + 4 + 8 + 8 + 4 + 8 + 15 + 1 + 32 :: Int64
    sz <- dataSize h
    check (sz == expected) ("payload size is exactly " ++ show expected ++ " bytes (got " ++ show sz ++ ")")
    ps <- dataPos h
    check (ps == expected) "position advanced to the end"

    setPos h 0
    v1 <- readI8 h;  check (v1 == -8) "read i8"
    v2 <- readU8 h;  check (v2 == 254) "read u8"
    v3 <- readI16 h; check (v3 == -12345) "read i16"
    v4 <- readU16 h; check (v4 == 43981) "read u16"
    v5 <- readI32 h; check (v5 == -123456789) "read i32"
    v6 <- readU32 h; check (v6 == 3735928559) "read u32"
    v7 <- readI64 h; check (v7 == -123456789012345) "read i64"
    v8 <- readU64 h; check (v8 == 81985529216486895) "read u64"
    v9 <- readF32 h; check (v9 == 2.75) "read f32"
    v10 <- readF64 h; check (v10 == 3.141592653589793) "read f64"
    v11 <- readString h; check (v11 == text) "read string (UTF-8 preserved)"
    back <- readUid h
    check (back == uid) "read uid"
    pe <- dataPos h
    check (pe == expected) "cursor at the end after reads"
    closeDataHandle h

    -- wire format corner cases
    h2 <- newDataHandle "empty"
    checkM (writeString h2 "") "write empty string"
    s1 <- dataSize h2
    check (s1 == 1) "empty string is a single NUL byte"
    setPos h2 0
    rs <- readString h2
    check (rs == "") "read empty string"
    closeDataHandle h2

    h3 <- newDataHandle "nul"
    checkM (writeBytesZ h3 (BS.pack [0x4A, 0x53, 0x4F, 0x4E])) "write raw bytes without NUL"
    setSize h3 4
    setPos h3 0
    s2 <- readString h3
    check (s2 == "JSON") ("fault tolerant read without NUL returns remaining bytes (" ++ s2 ++ ")")
    p2 <- dataPos h3
    check (p2 == 5) ("cursor moved to size + 1 (got " ++ show p2 ++ ")")
    closeDataHandle h3

    h4 <- newDataHandle "seq"
    _ <- writeString h4 "first"
    _ <- writeString h4 "second"
    setPos h4 0
    a <- readString h4
    b <- readString h4
    check (a == "first") "first of two strings"
    check (b == "second") "second of two strings"
    closeDataHandle h4

    h5 <- newDataHandlePermanent "perm"
    _ <- writeI32 h5 42
    setPos h5 0
    pv <- readI32 h5
    check (pv == 42) "permanent handle round trip"
    closeDataHandle h5

    -- side data on self-created handle
    h6 <- newDataHandle "side"
    suid <- p2pUid h6
    check (BS.length suid == 32 && BS.all (== 0) suid) "p2p_uid on a non-input handle is zero-filled"
    sname <- p2pName h6
    check (sname == "") "p2p_name on a non-input handle is empty"
    closeDataHandle h6

    -- app handle, registration, local dispatch
    fw <- newFramework
    app <- newApp fw "haskell_unit_app" "Haskell unit test app"
    let ap = appPtr app
    check (ap /= nullPtr) "app handle created"
    an <- appNameFromLib app
    check (an == "haskell_unit_app") "app name read back"
    r1 <- registerCall fw app "add" "a+b" $ \inp o -> do
        x <- readI32 inp
        y <- readI32 inp
        _ <- writeI32 o (x + y)
        return ()
    check r1 "register call add"
    r2 <- registerCall fw app "add" "duplicate" $ \_ _ -> return ()
    check (not r2) "duplicate registration rejected"

    nref <- newIORef (0 :: Int32)
    r3 <- registerNotify fw app "ping" "one-way" $ \inp -> do
        x <- readI32 inp
        writeIORef nref x
    check r3 "register notify ping"

    p <- newDataHandle "add"
    _ <- writeI32 p 5
    _ <- writeI32 p 7
    setPos p 0
    r <- localCall fw app p
    rsz <- dataSize r
    rv <- readI32 r
    check (rsz == 4 && rv == 12) "local_call add(5, 7) == 12"
    closeDataHandle r
    closeDataHandle p

    n <- newDataHandle "ping"
    _ <- writeI32 n 99
    setPos n 0
    localNotify fw app n
    nv <- readIORef nref
    check (nv == 99) "local_notify delivered value 99"
    closeDataHandle n

    p2h <- newDataHandle "ADD"
    _ <- writeI32 p2h 1
    _ <- writeI32 p2h 2
    setPos p2h 0
    r2h <- localCall fw app p2h
    r2v <- readI32 r2h
    check (r2v == 3) "local_call is case-insensitive on API name"
    closeDataHandle r2h
    closeDataHandle p2h

    u1 <- unregister fw app "ping"
    check u1 "unregister ping succeeds"
    p1 <- registerP2pCall fw "haskell_p2p_probe" "p2p probe" $ \_ o -> do
        _ <- writeI32 o 7
        return ()
    check p1 "register_p2p_call accepted"
    u2 <- unregisterP2p fw "haskell_p2p_probe"
    check u2 "unregister_p2p succeeds"

    -- options
    setQuiet True
    checkM (getBoolOption "Quiet") "Quiet option round trip (true)"
    setOverlapConnection True
    checkM (getBoolOption "Overlap_Connection") "Overlap_Connection option round trip"
    setWaitConnectionTimeout 12345
    w <- getOption "Wait_Connection_Timeout"
    check (w == "12345") "Wait_Connection_Timeout option round trip"
    setP2pName "haskell-unit-p2p"
    pn <- getOption "LF_P2P_name"
    check (pn == "haskell-unit-p2p") "LF_P2P_name option round trip"

    -- queries on an unprepared process
    ca <- checkApp "definitely_not_there"
    check (not ca) "check_app false for unknown app"
    wa <- waitForApi "definitely_not_there" "add" 300 50
    check (not wa) "wait_for_api times out on unknown app"
    cu <- checkUid (BS.replicate 32 0)
    check (not cu) "check_uid false for null uid"

    closeApp app
    shutdown
    pc <- readIORef passed
    fc <- readIORef failed
    putStrLn ("[RESULT] passed=" ++ show pc ++ " failed=" ++ show fc)
    when (fc > 0) exitFailure

