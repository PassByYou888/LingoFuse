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
procedure THPC_Instance_Pool.DoFree(var data: THPC_Base);
begin
  if data <> nil then
    begin
      if data.Instance_Ptr <> nil then
          data.Instance_Ptr^.data := nil;
      data.Instance_Ptr := nil;
    end;
end;

constructor THPC_Base.Create;
begin
  inherited Create;
  if HPC_Instance_Pool <> nil then
      Instance_Ptr := HPC_Instance_Pool.Add(self)
  else
      Instance_Ptr := nil;
end;

procedure THPC_Base.Do_Free_Instance_Ptr;
var
  p: THPC_Instance_Pool.PQueueStruct;
begin
  if Instance_Ptr <> nil then
    begin
      Instance_Ptr^.data := nil;
      p := Instance_Ptr;
      Instance_Ptr := nil;
      if HPC_Instance_Pool <> nil then
          HPC_Instance_Pool.Remove_P(p);
    end;
end;

destructor THPC_Base.Destroy;
begin
  Do_Free_Instance_Ptr();
  inherited Destroy;
end;

