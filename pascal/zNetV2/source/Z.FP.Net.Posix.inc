(*
MIT License

Copyright (c) 2026 by.LaoZhang qq600585

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*)
{ *
  * Posix.inc – helper function for sending data on POSIX systems.
  * This function wraps the send() system call and handles partial sends,
  * EINTR, and EAGAIN gracefully. It also sets MSG_NOSIGNAL on Linux to
  * avoid SIGPIPE, while on macOS it uses the SO_NOSIGPIPE socket option
  * (set elsewhere). The function returns the total number of bytes sent,
  * or -1 on error.
  *
  * The loop continues until either all bytes are sent, or a non‑recoverable
  * error occurs, or the socket would block (returns partial count).
}
function PosixSend(ASocket: THandle; ABuf: Pointer; ALen: Integer): Integer;
var
  LBuf: PByte;
  LSent, LError: Integer;
  LFlags: Integer;
begin
  Result := 0;

  // Choose flags: on Linux/Android/FreeBSD we use MSG_NOSIGNAL to avoid SIGPIPE.
  // On macOS, SIGPIPE is suppressed by SO_NOSIGPIPE, so we use 0.
  {$IF defined(MACOS) or defined(DARWIN) or defined(IOS) or defined(IPHONESIM)}
  LFlags := 0;
  {$ELSE}
  LFlags := MSG_NOSIGNAL;
  {$ENDIF}

  LBuf := ABuf;
  while (Result < ALen) do
  begin
    LSent := TSocketAPI.Send(ASocket, LBuf^, ALen - Result, LFlags);

    if (LSent < 0) then
    begin
      LError := GetLastError;

      if (LError = EINTR) then
        Continue
      else if (LError = EAGAIN) or (LError = EWOULDBLOCK) then
        Break
      else
        Exit(-1);
    end;

    Inc(Result, LSent);
    Inc(LBuf, LSent);
  end;
end;
