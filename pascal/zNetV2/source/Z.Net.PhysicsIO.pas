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
{ ****************************************************************************** }
{ * PhysicsIO interface, written by QQ 600585@qq.com                           * }
{ ****************************************************************************** }
unit Z.Net.PhysicsIO;

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
{$IFDEF FPC}
  {$IFDEF PhysicsIO_On_Synapse}
  Z.Net.Server.Synapse, Z.Net.Client.Synapse,
  {$ENDIF PhysicsIO_On_Synapse}
  {$IFDEF PhysicsIO_On_FPC_CrossSocket}
  Z.FP.Net.Server.CrossSocket, Z.FP.Net.Client.CrossSocket,
  {$ENDIF PhysicsIO_On_FPC_CrossSocket}

{$ELSE FPC}

{$IFDEF PhysicsIO_On_ICS}
  Z.Net.Server.ICS, Z.Net.Client.ICS,
{$ENDIF PhysicsIO_On_ICS}
{$IFDEF PhysicsIO_On_ICS9}
  Z.Net.Server.ICS9, Z.Net.Client.ICS9,
{$ENDIF PhysicsIO_On_ICS9}
{$IFDEF PhysicsIO_On_CrossSocket}
  Z.Net.Server.CrossSocket, Z.Net.Client.CrossSocket,
{$ENDIF PhysicsIO_On_CrossSocket}
{$IFDEF PhysicsIO_On_DIOCP}
  Z.Net.Server.DIOCP, Z.Net.Client.DIOCP,
{$ENDIF PhysicsIO_On_DIOCP}
{$IFDEF PhysicsIO_On_Indy}
  Z.Net.Server.Indy, Z.Net.Client.Indy,
{$ENDIF PhysicsIO_On_Indy}
{$IFDEF PhysicsIO_On_Synapse}
  Z.Net.Server.Synapse, Z.Net.Client.Synapse,
{$ENDIF PhysicsIO_On_Synapse}
{$IFDEF PhysicsIO_On_FPC_CrossSocket}
  Z.FP.Net.Server.CrossSocket, Z.FP.Net.Client.CrossSocket,
{$ENDIF PhysicsIO_On_FPC_CrossSocket}

{$ENDIF FPC}
  Z.Core;

type
{$IFDEF FPC}
  {$IFDEF PhysicsIO_On_Synapse}
  TPhysicsServer = TZNet_Server_Synapse;
  TPhysicsClient = TZNet_Client_Synapse;
  {$ENDIF PhysicsIO_On_Synapse}
  {$IFDEF PhysicsIO_On_FPC_CrossSocket}
  TPhysicsServer = TZNet_Server_FP_CrossSocket;
  TPhysicsClient = TZNet_Client_FP_CrossSocket;
  {$ENDIF PhysicsIO_On_FPC_CrossSocket}
{$ELSE FPC}
{$IFDEF PhysicsIO_On_ICS}
  TPhysicsServer = TZNet_Server_ICS;
  TPhysicsClient = TZNet_Client_ICS;
{$ENDIF PhysicsIO_On_ICS}
{$IFDEF PhysicsIO_On_ICS9}
  TPhysicsServer = TZNet_Server_ICS9;
  TPhysicsClient = TZNet_Client_ICS9;
{$ENDIF PhysicsIO_On_ICS9}
{$IFDEF PhysicsIO_On_CrossSocket}
  TPhysicsServer = TZNet_Server_CrossSocket;
  TPhysicsClient = TZNet_Client_CrossSocket;
{$ENDIF PhysicsIO_On_CrossSocket}
{$IFDEF PhysicsIO_On_DIOCP}
  TPhysicsServer = TZNet_Server_DIOCP;
  TPhysicsClient = TZNet_Client_DIOCP;
{$ENDIF PhysicsIO_On_DIOCP}
{$IFDEF PhysicsIO_On_Indy}
  TPhysicsServer = TZNet_Server_Indy;
  TPhysicsClient = TZNet_Client_Indy;
{$ENDIF PhysicsIO_On_Indy}
{$IFDEF PhysicsIO_On_Synapse}
  TPhysicsServer = TZNet_Server_Synapse;
  TPhysicsClient = TZNet_Client_Synapse;
{$ENDIF PhysicsIO_On_Synapse}
{$IFDEF PhysicsIO_On_FPC_CrossSocket}
  TPhysicsServer = TZNet_Server_FP_CrossSocket;
  TPhysicsClient = TZNet_Client_FP_CrossSocket;
{$ENDIF PhysicsIO_On_FPC_CrossSocket}
{$ENDIF FPC}

  TPhysicsService = TPhysicsServer;
  TZService = TPhysicsServer;
  TPhysicsTunnel = TPhysicsClient;
  TZClient = TPhysicsClient;
  TZTunnel = TPhysicsClient;

implementation

end.
