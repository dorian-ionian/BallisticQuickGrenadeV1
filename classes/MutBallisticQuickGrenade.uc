//-----------------------------------------------------------
// Server side of quick grenade throws. The client sends
// "mutate BQGCook <class>" when the quick key is held past the tap
// window, and "mutate BQGRelease <class>" when it comes up.
// A pending entry per player switches to the grenade, waits until
// it is ready, then cooks or throws at full power.
//-----------------------------------------------------------
class MutBallisticQuickGrenade extends xMutator;

#exec OBJ LOAD FILE=BCoreProV55.u

struct PendingGrenade
{
    var PlayerController PC;
    var string ClassName;   // empty = any BallisticHandGrenade with ammo
    var bool bCook;         // hold: start a cook once the grenade is ready
    var bool bHeld;         // cook is running, waiting for release
    var bool bThrow;        // release: throw as soon as possible
    var bool bThrown;       // throw done, switching back to Restore
    var Weapon Restore;     // weapon to return to after the throw
    var float Since;        // time the current stage started
    var bool bSwitching;    // server has asked for the grenade, not yet in hand
    var float SwitchWait;   // old weapon's put-down time, client still runs it
    var float ReadyAt;      // time the client's grenade is up and can throw
};

var array<PendingGrenade> Pending;
var array<BQGThrowSync> Syncs;

var float PollRate;     // how often Pending is processed
var float MaxWait;      // give up on a tap or cook start after this long
var float MaxHold;      // throw a cooked grenade after this long
var float RestoreWait;  // give up on switching back to the previous weapon after this long
var config bool bDebugLog;

final function Dbg(string S)
{
    if (bDebugLog)
        Log("BQG server t=" $ Level.TimeSeconds $ ": " $ S);
}

final function BallisticHandGrenade FindGrenade(Pawn P, string ClassName)
{
    local Inventory Inv;
    local BallisticHandGrenade G;

    for (Inv = P.Inventory; Inv != None; Inv = Inv.Inventory)
    {
        G = BallisticHandGrenade(Inv);
        if (G == None || G.AmmoAmount(0) < 1)
            continue;
        if (ClassName == "" || string(G.Class.Name) ~= ClassName)
            return G;
    }
    return None;
}

function Mutate(string MutateString, PlayerController Sender)
{
    local string Cmd, Arg;
    local int p;

    p = InStr(MutateString, " ");
    if (p < 0)
    {
        Cmd = MutateString;
        Arg = "";
    }
    else
    {
        Cmd = Left(MutateString, p);
        Arg = Mid(MutateString, p + 1);
    }

    if (Cmd ~= "BQGPrepare")
    {
        Request(Sender, Arg, true, false, false);
        return;
    }
    if (Cmd ~= "BQGCook")
    {
        Request(Sender, Arg, false, true, false);
        return;
    }
    if (Cmd ~= "BQGRelease")
    {
        Request(Sender, Arg, false, false, true);
        return;
    }
    Super.Mutate(MutateString, Sender);
}

final function BQGThrowSync SyncFor(PlayerController PC)
{
    local int i;
    local BQGThrowSync S;

    for (i = 0; i < Syncs.Length; i++)
    {
        if (Syncs[i] != None && Syncs[i].Thrower == PC)
            return Syncs[i];
    }
    S = Spawn(class'BQGThrowSync');
    if (S == None)
        return None;
    S.Thrower = PC;
    Syncs.Length = i + 1;
    Syncs[i] = S;
    return S;
}

// Only a key press (bPrepare) starts an entry. Cook and release for a player with no
// entry are ignored, so a release after a server-side cook throw can't throw again.
function Request(PlayerController PC, string ClassName, bool bPrepare, bool bCook, bool bThrow)
{
    local int i;
    local Pawn P;

    Dbg("Request prepare=" $ bPrepare $ " cook=" $ bCook $ " throw=" $ bThrow $ " class=" $ ClassName $ " pc=" $ PC);
    if (PC == None || PC.Pawn == None || PC.Pawn.Health <= 0)
    {
        Dbg("Request ignored: no living pawn");
        return;
    }

    SyncFor(PC);

    for (i = 0; i < Pending.Length; i++)
    {
        if (Pending[i].PC == PC)
            break;
    }

    // A new press after a throw starts over and keeps the weapon to restore
    if (i < Pending.Length && bPrepare && Pending[i].bThrown)
    {
        Pending[i].bThrown = false;
        Pending[i].bSwitching = false;
        Pending[i].ReadyAt = 0;
        Pending[i].Since = Level.TimeSeconds;
    }

    if (i == Pending.Length)
    {
        if (!bPrepare)
        {
            Dbg("Request ignored: no pending press");
            return;
        }
        P = PC.Pawn;
        Pending.Length = i + 1;
        Pending[i].PC = PC;
        Pending[i].ClassName = ClassName;
        Pending[i].Since = Level.TimeSeconds;
        if (BallisticHandGrenade(P.Weapon) == None)
            Pending[i].Restore = P.Weapon;
        if (Pending.Length == 1)
            SetTimer(PollRate, true);
    }

    if (bCook)
        Pending[i].bCook = true;
    if (bThrow)
        Pending[i].bThrow = true;

    Process(i);
}

function Drop(int i)
{
    local Pawn P;

    if (Pending[i].PC != None)
        P = Pending[i].PC.Pawn;
    Dbg("Drop cook=" $ Pending[i].bCook $ " held=" $ Pending[i].bHeld $ " throw=" $ Pending[i].bThrow $ " thrown=" $ Pending[i].bThrown $ " age=" $ (Level.TimeSeconds - Pending[i].Since));
    if (P != None && P.Weapon != None)
        Dbg("  weapon=" $ P.Weapon $ " state=" $ P.Weapon.GetStateName() $ " clientState=" $ P.Weapon.ClientState $ " pending=" $ P.PendingWeapon $ " health=" $ P.Health);
    Pending.Remove(i, 1);
    if (Pending.Length == 0)
        SetTimer(0, false);
}

function Process(int i)
{
    local PendingGrenade E;
    local Pawn P;
    local BallisticHandGrenade G;
    local float Now;

    E = Pending[i];
    if (E.PC == None || E.PC.Pawn == None)
    {
        Drop(i);
        return;
    }

    P = E.PC.Pawn;
    Now = Level.TimeSeconds;
    if (P.Health <= 0)
    {
        Drop(i);
        return;
    }

    // After a throw, switch back to the weapon the player was holding
    if (E.bThrown)
    {
        if (E.Restore == None || E.Restore.Owner != P || P.Weapon == E.Restore || Now - E.Since > RestoreWait)
        {
            Drop(i);
            return;
        }
        // Retried every poll: the grenade refuses PutDown while it is still firing or cooking
        P.PendingWeapon = E.Restore;
        if (P.Weapon == None)
            P.ChangedWeapon();
        else
            P.Weapon.PutDown();
        return;
    }

    // A cook in progress must be thrown from the hand it started in
    if (E.bHeld)
    {
        G = BallisticHandGrenade(P.Weapon);
        if (G == None)
        {
            Drop(i);
            return;
        }
        if (E.bThrow || Now - E.Since > MaxHold)
        {
            ThrowGrenade(G, E.PC);
            E.bHeld = false;
            E.bThrown = true;
            E.Since = Now;
            Pending[i] = E;
        }
        return;
    }

    G = FindGrenade(P, E.ClassName);
    if (G == None)
    {
        Drop(i);
        return;
    }

    // Bring the grenade up first
    if (P.Weapon != G)
    {
        if (!E.bSwitching)
        {
            E.bSwitching = true;
            if (BallisticWeapon(P.Weapon) != None)
                E.SwitchWait = BallisticWeapon(P.Weapon).PutDownTime;
            Pending[i] = E;
        }
        P.PendingWeapon = G;
        P.ChangedWeapon();
        if (Now - E.Since > MaxWait)
            Drop(i);
        return;
    }

    // The server switches instantly, but the client still puts the old weapon down
    // and brings the grenade up. Wait for that before throwing.
    if (E.bSwitching)
    {
        E.bSwitching = false;
        E.ReadyAt = Now + E.SwitchWait + G.BringUpTime;
        Pending[i] = E;
    }
    if (Now < E.ReadyAt)
        return;

    // The server never sees WS_ReadyToFire for a weapon the client brought up (client-side
    // bring-up only), so wait on the put-down state and the fire cooldown instead
    if (G.ClientState == WS_PutDown || G.BFireMode[0].NextFireTime > Now)
    {
        if (Now - E.Since > MaxWait)
            Drop(i);
        return;
    }

    // Release before the cook started: a plain full power throw
    if (E.bThrow)
    {
        ThrowGrenade(G, E.PC);
        E.bThrown = true;
        E.Since = Now;
        Pending[i] = E;
        return;
    }

    if (E.bCook)
    {
        G.ServerStartReload();
        if (G.ClipReleaseTime > 0)
        {
            E.bCook = false;
            E.bHeld = true;
            E.Since = Now;
            Pending[i] = E;
            return;
        }
    }

    if (Now - E.Since > MaxWait)
        Drop(i);
}

// Full power, cooked or not: HoldTime 1.2 gives a throw power of 1.0
function ThrowGrenade(BallisticHandGrenade G, PlayerController PC)
{
    local int SavedMode;
    local int Before;
    local BQGThrowSync S;

    SavedMode = G.CurrentWeaponMode;
    Before = G.AmmoAmount(0);
    Dbg("ThrowGrenade allow=" $ G.BFireMode[0].AllowFire() $ " ready=" $ G.ClientState $ " ammo=" $ Before $ " clipRelease=" $ G.ClipReleaseTime);
    G.CurrentWeaponMode = 0;
    G.BFireMode[0].HoldTime = 1.2;
    if (G.BFireMode[0].AllowFire())
    {
        S = SyncFor(PC);
        if (S != None)
            S.ThrowSeq++;
    }
    G.BFireMode[0].ModeDoFire();
    G.CurrentWeaponMode = SavedMode;
    Dbg("ThrowGrenade done ammo " $ Before $ " -> " $ G.AmmoAmount(0));
}

event Timer()
{
    local int i;

    for (i = Pending.Length - 1; i >= 0; i--)
    {
        if (i < Pending.Length)
            Process(i);
    }
}

simulated function ClientSideInitialization(PlayerController PC)
{
    if (AddAnInteraction(PC, "BallisticQuickGrenadeV1.BQGInteraction") == None)
        Log("BQG: could not add BQGInteraction on client");
}

defaultproperties
{
    bAddToServerPackages=True
    FriendlyName="Ballistic Quick Grenade"
    Description="Quick throw a full power grenade with one key, or cook it by holding the key. Grenade wheel selects the quick throw type."
    PollRate=0.05
    MaxWait=2.0
    MaxHold=2.5
    RestoreWait=3.0
    bDebugLog=True
}
