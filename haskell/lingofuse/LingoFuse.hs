{-# LANGUAGE ForeignFunctionInterface #-}
module LingoFuse where

import Foreign
import Foreign.C.Types (CInt(..), CFloat(..), CDouble(..))
import Foreign.C.String
import qualified Data.ByteString as BS
import qualified Data.ByteString.Char8 as BC
import qualified Data.ByteString.Unsafe as BU
import qualified Data.IntMap.Strict as IM
import qualified Data.Map.Strict as M
import Data.IORef
import Control.Monad (when)
import Data.Char (toLower)
import Data.Word
import Data.Int

-- ---- foreign imports: flat C bridge --------------------------------------
foreign import ccall "lfx_load" c_load :: CString -> IO CInt
foreign import ccall "lfx_loaded" c_loaded :: IO CInt
foreign import ccall "lfx_last_error" c_last_error :: IO CString
foreign import ccall "lfx_version" c_version :: IO CString
foreign import ccall "lfx_unload" c_unload :: IO ()
foreign import ccall "lfx_free" c_free :: Ptr () -> IO ()
foreign import ccall "lfx_now_ms" c_now_ms :: IO Int64
foreign import ccall "lfx_sleep_ms" c_sleep_ms :: Int32 -> IO ()

foreign import ccall "lfx_poll" c_poll :: Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_event_reply" c_event_reply :: Int32 -> IO CInt
foreign import ccall "lfx_event_release" c_event_release :: Int32 -> IO CInt
foreign import ccall "lfx_events_clear" c_events_clear :: IO CInt

foreign import ccall "lfx_data_create" c_data_create :: CString -> IO (Ptr ())
foreign import ccall "lfx_data_create_permanent" c_data_create_permanent :: CString -> IO (Ptr ())
foreign import ccall "lfx_data_free" c_data_free :: Ptr () -> IO ()
foreign import ccall "lfx_data_buffer" c_data_buffer :: Ptr () -> IO (Ptr ())
foreign import ccall "lfx_data_write" c_data_write :: Ptr () -> Ptr () -> Int64 -> IO Int64
foreign import ccall "lfx_data_read" c_data_read :: Ptr () -> Ptr () -> Int64 -> IO Int64
foreign import ccall "lfx_data_pos" c_data_pos :: Ptr () -> IO Int64
foreign import ccall "lfx_data_setpos" c_data_setpos :: Ptr () -> Int64 -> IO ()
foreign import ccall "lfx_data_size" c_data_size :: Ptr () -> IO Int64
foreign import ccall "lfx_data_setsize" c_data_setsize :: Ptr () -> Int64 -> IO ()
foreign import ccall "lfx_data_p2p_uid" c_data_p2p_uid :: Ptr () -> Ptr Word8 -> IO CInt
foreign import ccall "lfx_data_p2p_name" c_data_p2p_name :: Ptr () -> CString -> Int32 -> IO CInt

foreign import ccall "lfx_write_i8" c_write_i8 :: Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_write_u8" c_write_u8 :: Ptr () -> Word32 -> IO CInt
foreign import ccall "lfx_write_i16" c_write_i16 :: Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_write_u16" c_write_u16 :: Ptr () -> Word32 -> IO CInt
foreign import ccall "lfx_write_i32" c_write_i32 :: Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_write_u32" c_write_u32 :: Ptr () -> Word32 -> IO CInt
foreign import ccall "lfx_write_i64" c_write_i64 :: Ptr () -> Int64 -> IO CInt
foreign import ccall "lfx_write_u64" c_write_u64 :: Ptr () -> Word64 -> IO CInt
foreign import ccall "lfx_write_f32" c_write_f32 :: Ptr () -> Float -> IO CInt
foreign import ccall "lfx_write_f64" c_write_f64 :: Ptr () -> Double -> IO CInt
foreign import ccall "lfx_write_string" c_write_string :: Ptr () -> CString -> IO CInt
foreign import ccall "lfx_write_bytes_z" c_write_bytes_z :: Ptr () -> Ptr Word8 -> Int32 -> IO CInt
foreign import ccall "lfx_write_uid" c_write_uid :: Ptr () -> Ptr Word8 -> IO CInt

foreign import ccall "lfx_read_i8" c_read_i8 :: Ptr () -> Ptr Int32 -> IO CInt
foreign import ccall "lfx_read_u8" c_read_u8 :: Ptr () -> Ptr Word32 -> IO CInt
foreign import ccall "lfx_read_i16" c_read_i16 :: Ptr () -> Ptr Int32 -> IO CInt
foreign import ccall "lfx_read_u16" c_read_u16 :: Ptr () -> Ptr Word32 -> IO CInt
foreign import ccall "lfx_read_i32" c_read_i32 :: Ptr () -> Ptr Int32 -> IO CInt
foreign import ccall "lfx_read_u32" c_read_u32 :: Ptr () -> Ptr Word32 -> IO CInt
foreign import ccall "lfx_read_i64" c_read_i64 :: Ptr () -> Ptr Int64 -> IO CInt
foreign import ccall "lfx_read_u64" c_read_u64 :: Ptr () -> Ptr Word64 -> IO CInt
foreign import ccall "lfx_read_f32" c_read_f32 :: Ptr () -> Ptr Float -> IO CInt
foreign import ccall "lfx_read_f64" c_read_f64 :: Ptr () -> Ptr Double -> IO CInt
foreign import ccall "lfx_read_string_alloc" c_read_string_alloc :: Ptr () -> IO CString
foreign import ccall "lfx_read_uid" c_read_uid :: Ptr () -> Ptr Word8 -> IO CInt

foreign import ccall "lfx_app_create" c_app_create :: CString -> CString -> IO (Ptr ())
foreign import ccall "lfx_app_free" c_app_free :: Ptr () -> IO ()
foreign import ccall "lfx_app_name" c_app_name :: Ptr () -> CString -> Int32 -> IO Int32
foreign import ccall "lfx_generate_app_name" c_generate_app_name :: CString -> Int32 -> IO Int32
foreign import ccall "lfx_register_call" c_register_call :: Ptr () -> Int32 -> CString -> CString -> IO CInt
foreign import ccall "lfx_register_notify" c_register_notify :: Ptr () -> Int32 -> CString -> CString -> IO CInt
foreign import ccall "lfx_unregister" c_unregister :: Ptr () -> CString -> IO CInt
foreign import ccall "lfx_register_p2p_call" c_register_p2p_call :: Int32 -> CString -> CString -> IO CInt
foreign import ccall "lfx_register_p2p_notify" c_register_p2p_notify :: Int32 -> CString -> CString -> IO CInt
foreign import ccall "lfx_unregister_p2p" c_unregister_p2p :: CString -> IO CInt

foreign import ccall "lfx_reset_prepare" c_reset_prepare :: IO ()
foreign import ccall "lfx_prepare_service" c_prepare_service :: CString -> CString -> IO CInt
foreign import ccall "lfx_prepare_client" c_prepare_client :: CString -> Ptr () -> IO CInt
foreign import ccall "lfx_prepare_done" c_prepare_done :: IO CInt
foreign import ccall "lfx_exit_main_thread" c_exit_main_thread :: IO ()
foreign import ccall "lfx_check_main_thread" c_check_main_thread :: IO CInt
foreign import ccall "lfx_shutdown" c_shutdown :: IO ()

foreign import ccall "lfx_call" c_call :: CString -> Ptr () -> Word64 -> IO (Ptr ())
foreign import ccall "lfx_async_call" c_async_call :: CString -> Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_async_sequenced_call" c_async_sequenced_call :: CString -> Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_notify" c_notify :: CString -> Ptr () -> IO ()
foreign import ccall "lfx_sequenced_notify" c_sequenced_notify :: CString -> Ptr () -> IO ()
foreign import ccall "lfx_uid_call" c_uid_call :: Ptr Word8 -> Ptr () -> Word64 -> IO (Ptr ())
foreign import ccall "lfx_p2pname_call" c_p2pname_call :: CString -> Ptr () -> Word64 -> IO (Ptr ())
foreign import ccall "lfx_uid_notify" c_uid_notify :: Ptr Word8 -> Ptr () -> IO ()
foreign import ccall "lfx_p2pname_notify" c_p2pname_notify :: CString -> Ptr () -> IO ()
foreign import ccall "lfx_uid_async_call" c_uid_async_call :: Ptr Word8 -> Ptr () -> Int32 -> IO CInt
foreign import ccall "lfx_p2pname_async_call" c_p2pname_async_call :: CString -> Ptr () -> Int32 -> IO CInt

foreign import ccall "lfx_check_app" c_check_app :: CString -> IO CInt
foreign import ccall "lfx_check_api" c_check_api :: CString -> CString -> IO CInt
foreign import ccall "lfx_check_uid" c_check_uid :: Ptr Word8 -> IO CInt
foreign import ccall "lfx_check_p2pname" c_check_p2pname :: CString -> IO CInt
foreign import ccall "lfx_set_option" c_set_option :: CString -> CString -> IO ()
foreign import ccall "lfx_get_option" c_get_option :: CString -> CString -> Int32 -> IO Int32
foreign import ccall "lfx_status_count" c_status_count :: IO CInt
foreign import ccall "lfx_post_status" c_post_status :: CString -> IO ()
foreign import ccall "lfx_set_network_event" c_set_network_event :: CInt -> IO ()

-- ---- helpers ---------------------------------------------------------------
withC :: String -> (CString -> IO a) -> IO a
withC s f = withCString s f

withC2 :: String -> String -> (CString -> CString -> IO a) -> IO a
withC2 a b f = withCString a $ \ca -> withCString b $ \cb -> f ca cb

-- =========================================================================
-- DataHandle
-- =========================================================================
data DataHandle = DataHandle
    { dhPtr :: Ptr ()
    , dhMethod :: String
    }

newDataHandle :: String -> IO DataHandle
newDataHandle name = withCString name $ \c -> do
    p <- c_data_create c
    return (DataHandle p name)

newDataHandlePermanent :: String -> IO DataHandle
newDataHandlePermanent name = withCString name $ \c -> do
    p <- c_data_create_permanent c
    return (DataHandle p name)

newDataHandleRaw :: Ptr () -> String -> IO DataHandle
newDataHandleRaw p name = return (DataHandle p name)

closeDataHandle :: DataHandle -> IO ()
closeDataHandle dh = c_data_free (dhPtr dh)

dataSize :: DataHandle -> IO Int64
dataSize dh = c_data_size (dhPtr dh)

dataPos :: DataHandle -> IO Int64
dataPos dh = c_data_pos (dhPtr dh)

setPos :: DataHandle -> Int64 -> IO ()
setPos dh p = c_data_setpos (dhPtr dh) p

setSize :: DataHandle -> Int64 -> IO ()
setSize dh s = c_data_setsize (dhPtr dh) s

writeI8 :: DataHandle -> Int8 -> IO Bool
writeI8 dh v = (/= 0) <$> c_write_i8 (dhPtr dh) (fromIntegral v)

writeU8 :: DataHandle -> Word8 -> IO Bool
writeU8 dh v = (/= 0) <$> c_write_u8 (dhPtr dh) (fromIntegral v)

writeI16 :: DataHandle -> Int16 -> IO Bool
writeI16 dh v = (/= 0) <$> c_write_i16 (dhPtr dh) (fromIntegral v)

writeU16 :: DataHandle -> Word16 -> IO Bool
writeU16 dh v = (/= 0) <$> c_write_u16 (dhPtr dh) (fromIntegral v)

writeI32 :: DataHandle -> Int32 -> IO Bool
writeI32 dh v = (/= 0) <$> c_write_i32 (dhPtr dh) v

writeU32 :: DataHandle -> Word32 -> IO Bool
writeU32 dh v = (/= 0) <$> c_write_u32 (dhPtr dh) v

writeI64 :: DataHandle -> Int64 -> IO Bool
writeI64 dh v = (/= 0) <$> c_write_i64 (dhPtr dh) v

writeU64 :: DataHandle -> Word64 -> IO Bool
writeU64 dh v = (/= 0) <$> c_write_u64 (dhPtr dh) v

writeF32 :: DataHandle -> Float -> IO Bool
writeF32 dh v = (/= 0) <$> c_write_f32 (dhPtr dh) v

writeF64 :: DataHandle -> Double -> IO Bool
writeF64 dh v = (/= 0) <$> c_write_f64 (dhPtr dh) v

writeString :: DataHandle -> String -> IO Bool
writeString dh s = withCString s $ \c -> (/= 0) <$> c_write_string (dhPtr dh) c

writeBytesZ :: DataHandle -> BS.ByteString -> IO Bool
writeBytesZ dh bs = BU.unsafeUseAsCStringLen bs $ \(p, len) ->
    (/= 0) <$> c_write_bytes_z (dhPtr dh) (castPtr p) (fromIntegral len)

writeUid :: DataHandle -> BS.ByteString -> IO Bool
writeUid dh bs = BU.unsafeUseAsCString bs $ \p ->
    (/= 0) <$> c_write_uid (dhPtr dh) (castPtr p)

readI8 :: DataHandle -> IO Int8
readI8 dh = alloca $ \p -> do
    r <- c_read_i8 (dhPtr dh) p
    if r == 1 then fromIntegral <$> peek p else return 0

readU8 :: DataHandle -> IO Word8
readU8 dh = alloca $ \p -> do
    r <- c_read_u8 (dhPtr dh) p
    if r == 1 then fromIntegral <$> peek p else return 0

readI16 :: DataHandle -> IO Int16
readI16 dh = alloca $ \p -> do
    r <- c_read_i16 (dhPtr dh) p
    if r == 1 then fromIntegral <$> peek p else return 0

readU16 :: DataHandle -> IO Word16
readU16 dh = alloca $ \p -> do
    r <- c_read_u16 (dhPtr dh) p
    if r == 1 then fromIntegral <$> peek p else return 0

readI32 :: DataHandle -> IO Int32
readI32 dh = alloca $ \p -> do
    r <- c_read_i32 (dhPtr dh) p
    if r == 1 then peek p else return 0

readU32 :: DataHandle -> IO Word32
readU32 dh = alloca $ \p -> do
    r <- c_read_u32 (dhPtr dh) p
    if r == 1 then peek p else return 0

readI64 :: DataHandle -> IO Int64
readI64 dh = alloca $ \p -> do
    r <- c_read_i64 (dhPtr dh) p
    if r == 1 then peek p else return 0

readU64 :: DataHandle -> IO Word64
readU64 dh = alloca $ \p -> do
    r <- c_read_u64 (dhPtr dh) p
    if r == 1 then peek p else return 0

readF32 :: DataHandle -> IO Float
readF32 dh = alloca $ \p -> do
    r <- c_read_f32 (dhPtr dh) p
    if r == 1 then peek p else return 0

readF64 :: DataHandle -> IO Double
readF64 dh = alloca $ \p -> do
    r <- c_read_f64 (dhPtr dh) p
    if r == 1 then peek p else return 0

readString :: DataHandle -> IO String
readString dh = do
    p <- c_read_string_alloc (dhPtr dh)
    if p == nullPtr then return "" else do
        s <- peekCString p
        c_free (castPtr p)
        return s

readUid :: DataHandle -> IO BS.ByteString
readUid dh = allocaBytes 32 $ \buf -> do
    r <- c_read_uid (dhPtr dh) buf
    if r == 1 then BS.packCStringLen (castPtr buf, 32) else return (BS.replicate 32 0)

p2pUid :: DataHandle -> IO BS.ByteString
p2pUid dh = allocaBytes 32 $ \buf -> do
    r <- c_data_p2p_uid (dhPtr dh) buf
    if r == 1 then BS.packCStringLen (castPtr buf, 32) else return (BS.replicate 32 0)

p2pName :: DataHandle -> IO String
p2pName dh = allocaBytes 512 $ \buf -> do
    _ <- c_data_p2p_name (dhPtr dh) buf 512
    peekCString buf

-- =========================================================================
-- AppHandle / Framework
-- =========================================================================
data AppHandle = AppHandle
    { appPtr :: Ptr ()
    , appName :: String
    }

data Framework = Framework
    { fwCallHandlers   :: IORef (IM.IntMap (DataHandle -> DataHandle -> IO ()))
    , fwNotifyHandlers :: IORef (IM.IntMap (DataHandle -> IO ()))
    , fwCallIds        :: IORef (M.Map String Int)
    , fwNotifyIds      :: IORef (M.Map String Int)
    , fwNextId         :: IORef Int
    , fwAsyncHandlers  :: IORef (IM.IntMap (Int32 -> DataHandle -> IO ()))
    }

newFramework :: IO Framework
newFramework = do
    c <- newIORef IM.empty
    n <- newIORef IM.empty
    ci <- newIORef M.empty
    ni <- newIORef M.empty
    nx <- newIORef (100 :: Int)
    ah <- newIORef IM.empty
    return (Framework c n ci ni nx ah)

allocId :: Framework -> IO Int
allocId fw = do
    i <- readIORef (fwNextId fw)
    writeIORef (fwNextId fw) (i + 1)
    return i

newApp :: Framework -> String -> String -> IO AppHandle
newApp _ name desc = withC2 name desc $ \cn cd -> do
    p <- c_app_create cn cd
    return (AppHandle p name)

appNameFromLib :: AppHandle -> IO String
appNameFromLib app = allocaBytes 512 $ \buf -> do
    _ <- c_app_name (appPtr app) buf 512
    peekCString buf

closeApp :: AppHandle -> IO ()
closeApp app = c_app_free (appPtr app)

registerCall :: Framework -> AppHandle -> String -> String -> (DataHandle -> DataHandle -> IO ()) -> IO Bool
registerCall fw app method desc cb = do
    i <- allocId fw
    ok <- withC2 method desc $ \cm cd -> (/= 0) <$> c_register_call (appPtr app) (fromIntegral i) cm cd
    when ok $ do
        modifyIORef' (fwCallHandlers fw) (IM.insert i cb)
        modifyIORef' (fwCallIds fw) (M.insert (map toLower method) i)
    return ok

registerNotify :: Framework -> AppHandle -> String -> String -> (DataHandle -> IO ()) -> IO Bool
registerNotify fw app method desc cb = do
    i <- allocId fw
    ok <- withC2 method desc $ \cm cd -> (/= 0) <$> c_register_notify (appPtr app) (fromIntegral i) cm cd
    when ok $ do
        modifyIORef' (fwNotifyHandlers fw) (IM.insert i cb)
        modifyIORef' (fwNotifyIds fw) (M.insert (map toLower method) i)
    return ok

unregister :: Framework -> AppHandle -> String -> IO Bool
unregister _ app method = withCString method $ \cm -> (/= 0) <$> c_unregister (appPtr app) cm

registerP2pCall :: Framework -> String -> String -> (DataHandle -> DataHandle -> IO ()) -> IO Bool
registerP2pCall fw method desc cb = do
    i <- allocId fw
    ok <- withC2 method desc $ \cm cd -> (/= 0) <$> c_register_p2p_call (fromIntegral i) cm cd
    when ok $ do
        modifyIORef' (fwCallHandlers fw) (IM.insert i cb)
        modifyIORef' (fwCallIds fw) (M.insert (map toLower method) i)
    return ok

registerP2pNotify :: Framework -> String -> String -> (DataHandle -> IO ()) -> IO Bool
registerP2pNotify fw method desc cb = do
    i <- allocId fw
    ok <- withC2 method desc $ \cm cd -> (/= 0) <$> c_register_p2p_notify (fromIntegral i) cm cd
    when ok $ do
        modifyIORef' (fwNotifyHandlers fw) (IM.insert i cb)
        modifyIORef' (fwNotifyIds fw) (M.insert (map toLower method) i)
    return ok

unregisterP2p :: Framework -> String -> IO Bool
unregisterP2p _ method = withCString method $ \cm -> (/= 0) <$> c_unregister_p2p cm

localCall :: Framework -> AppHandle -> DataHandle -> IO DataHandle
localCall fw _ param = do
    ids <- readIORef (fwCallIds fw)
    let key = map toLower (dhMethod param)
    case M.lookup key ids of
        Nothing -> error ("local_call: no handler for " ++ dhMethod param)
        Just i -> do
            hs <- readIORef (fwCallHandlers fw)
            res <- newDataHandle (dhMethod param)
            case IM.lookup i hs of
                Just cb -> cb param res
                Nothing -> return ()
            setPos res 0
            return res

localNotify :: Framework -> AppHandle -> DataHandle -> IO ()
localNotify fw _ param = do
    ids <- readIORef (fwNotifyIds fw)
    let key = map toLower (dhMethod param)
    case M.lookup key ids of
        Nothing -> error ("local_notify: no handler for " ++ dhMethod param)
        Just i -> do
            hs <- readIORef (fwNotifyHandlers fw)
            case IM.lookup i hs of
                Just cb -> cb param
                Nothing -> return ()

pumpOnce :: Framework -> Int32 -> IO Bool
pumpOnce fw timeout = allocaBytes 288 $ \buf -> do
    r <- c_poll buf timeout
    if r /= 1 then return False else do
        kind    <- peekByteOff buf 0  :: IO Int32
        handler <- peekByteOff buf 4  :: IO Int32
        eid     <- peekByteOff buf 8  :: IO Int32
        inp     <- peekByteOff buf 16 :: IO (Ptr ())
        outp    <- peekByteOff buf 24 :: IO (Ptr ())
        st      <- peekByteOff buf 12 :: IO Int32
        case kind of
            1 -> do
                let din = DataHandle inp ""
                let dout = DataHandle outp ""
                hs <- readIORef (fwCallHandlers fw)
                case IM.lookup (fromIntegral handler) hs of
                    Just cb -> cb din dout
                    Nothing -> return ()
                _ <- c_event_reply eid
                return ()
            2 -> do
                hs <- readIORef (fwNotifyHandlers fw)
                case IM.lookup (fromIntegral handler) hs of
                    Just cb -> cb (DataHandle inp "")
                    Nothing -> return ()
                _ <- c_event_release eid
                return ()
            3 -> do
                hs <- readIORef (fwAsyncHandlers fw)
                case IM.lookup (fromIntegral handler) hs of
                    Just cb -> do
                        modifyIORef' (fwAsyncHandlers fw) (IM.delete (fromIntegral handler))
                        cb st (DataHandle inp "")
                    Nothing -> return ()
                _ <- c_event_release eid
                return ()
            _ -> do
                _ <- c_event_release eid
                return ()
        return True

pump :: Framework -> Int -> Int32 -> IO Int
pump fw maxEvents timeout = go maxEvents timeout 0
  where
    go 0 _ n = return n
    go k t n = do
        got <- pumpOnce fw t
        if not got then return n else go (k - 1) 0 (n + 1)

call :: Framework -> String -> DataHandle -> Word64 -> IO DataHandle
call _ target param timeout = do
    p <- withCString target $ \c -> c_call c (dhPtr param) timeout
    return (DataHandle p (dhMethod param))

notify :: Framework -> String -> DataHandle -> IO ()
notify _ target param = withCString target $ \c -> c_notify c (dhPtr param)

asyncCall :: Framework -> String -> DataHandle -> Int32 -> IO Bool
asyncCall _ target param tag = withCString target $ \c -> (/= 0) <$> c_async_call c (dhPtr param) tag

-- =========================================================================
-- LingoFuse static facade
-- =========================================================================
loadRuntime :: String -> IO Bool
loadRuntime path = withCString path $ \c -> (/= 0) <$> c_load c

isLoaded :: IO Bool
isLoaded = (/= 0) <$> c_loaded

lastError :: IO String
lastError = c_last_error >>= peekCString

version :: IO String
version = c_version >>= peekCString

bridgeVersion :: String
bridgeVersion = "1.0.0"

unload :: IO ()
unload = c_unload

sleepMs :: Int32 -> IO ()
sleepMs = c_sleep_ms

generateAppName :: IO String
generateAppName = allocaBytes 512 $ \buf -> do
    _ <- c_generate_app_name buf 512
    peekCString buf

setOption :: String -> String -> IO ()
setOption name value = withC2 name value c_set_option

getOption :: String -> IO String
getOption name = withCString name $ \cn -> allocaBytes 1024 $ \buf -> do
    _ <- c_get_option cn buf 1024
    peekCString buf

setQuiet :: Bool -> IO ()
setQuiet flag = setOption "Quiet" (if flag then "true" else "false")

setOverlapConnection :: Bool -> IO ()
setOverlapConnection flag = setOption "Overlap_Connection" (if flag then "true" else "false")

setWaitConnectionTimeout :: Int32 -> IO ()
setWaitConnectionTimeout ms = setOption "Wait_Connection_Timeout" (show ms)

setP2pName :: String -> IO ()
setP2pName name = setOption "LF_P2P_name" name

getBoolOption :: String -> IO Bool
getBoolOption name = do
    v <- getOption name
    let s = map toLower (filter (`notElem` " \t\r\n") v)
    return (s == "true" || s == "1")

checkApp :: String -> IO Bool
checkApp name = withCString name $ \c -> (/= 0) <$> c_check_app c

checkApi :: String -> String -> IO Bool
checkApi app api = withC2 app api $ \ca ci -> (/= 0) <$> c_check_api ca ci

checkUid :: BS.ByteString -> IO Bool
checkUid uid = BU.unsafeUseAsCString uid $ \p -> (/= 0) <$> c_check_uid (castPtr p)

checkP2pName :: String -> IO Bool
checkP2pName name = withCString name $ \c -> (/= 0) <$> c_check_p2pname c

waitForApi :: String -> String -> Int32 -> Int32 -> IO Bool
waitForApi app api timeout step = go 0
  where
    go waited = do
        ok <- checkApi app api
        if ok then return True
        else if waited >= timeout then return False
        else do
            sleepMs step
            go (waited + step)

shutdown :: IO ()
shutdown = c_shutdown

registerAsync :: Framework -> Int32 -> (Int32 -> DataHandle -> IO ()) -> IO ()
registerAsync fw tag cb = modifyIORef' (fwAsyncHandlers fw) (IM.insert (fromIntegral tag) cb)

callUid :: Framework -> BS.ByteString -> DataHandle -> Word64 -> IO DataHandle
callUid _ uid param timeout = BU.unsafeUseAsCString uid $ \u -> do
    p <- c_uid_call (castPtr u) (dhPtr param) timeout
    return (DataHandle p (dhMethod param))

notifyUid :: Framework -> BS.ByteString -> DataHandle -> IO ()
notifyUid _ uid param = BU.unsafeUseAsCString uid $ \u -> c_uid_notify (castPtr u) (dhPtr param)

asyncCallUid :: Framework -> BS.ByteString -> DataHandle -> Int32 -> IO Bool
asyncCallUid _ uid param tag = BU.unsafeUseAsCString uid $ \u -> (/= 0) <$> c_uid_async_call (castPtr u) (dhPtr param) tag

callP2p :: Framework -> String -> DataHandle -> Word64 -> IO DataHandle
callP2p _ name param timeout = withCString name $ \n -> do
    p <- c_p2pname_call n (dhPtr param) timeout
    return (DataHandle p (dhMethod param))

notifyP2p :: Framework -> String -> DataHandle -> IO ()
notifyP2p _ name param = withCString name $ \n -> c_p2pname_notify n (dhPtr param)

asyncCallP2p :: Framework -> String -> DataHandle -> Int32 -> IO Bool
asyncCallP2p _ name param tag = withCString name $ \n -> (/= 0) <$> c_p2pname_async_call n (dhPtr param) tag

resetPrepare :: IO ()
resetPrepare = c_reset_prepare

prepareService :: String -> String -> IO Bool
prepareService a b = withC2 a b (\ca cb -> (/= 0) <$> c_prepare_service ca cb)

prepareClient :: String -> AppHandle -> IO Bool
prepareClient a app = withCString a $ \ca -> (/= 0) <$> c_prepare_client ca (appPtr app)

prepareDone :: IO Bool
prepareDone = (/= 0) <$> c_prepare_done