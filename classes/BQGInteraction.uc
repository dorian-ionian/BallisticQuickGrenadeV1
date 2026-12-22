//-----------------------------------------------------------
// Client side of the grenade quick throw and grenade wheel.
// Quick key: a tap throws at full power, holding it cooks the grenade.
// Wheel key: opens a radial menu of the grenades in inventory. Releasing
// it sets the grenade the quick key throws. The wheel is driven by camera
// turning, so the camera still moves while the wheel is open.
//-----------------------------------------------------------
class BQGInteraction extends Interaction
    config(BallisticQuickGrenadeV1);

#exec OBJ LOAD FILE=BCoreProV55.u

const BQG_TAU = 6.2831853;
const MaxSlices = 8;

var config EInputKey QuickKey;
var config EInputKey WheelKey;
var config string QuickClass;   // grenade class the quick key throws, empty = any

var localized string MenuName;
var localized string MenuHelp;

var bool bMenuModified;

var bool bQuickDown;
var bool bCookSent;
var float HeldTime;
var float CookDelay;            // hold longer than this to cook instead of tapping
var BQGThrowSync ThrowSync;     // this player's server throw counter
var byte LastThrowSeq;
var bool bThrowAnimPending;     // a throw happened, its fire anim not yet played
var float ThrowAnimExpire;
var float NextSyncSearch;
var Weapon PrevWeapon;          // weapon held before the quick key, selected again after the throw
var bool bRestoreWanted;        // key released, switch back once the throw is done
var bool bRestoreReady;         // the server has thrown
var float RestoreExpire;
var config bool bDebugLog;

var bool bWheelOpen;
var string SliceName[MaxSlices];
var string SliceClass[MaxSlices];
var int SliceCount[MaxSlices];
var int NumSlices;
var int Selected;
var float CursorX, CursorY;
var float TurnSens;             // cursor pixels per rotator unit of camera turn
var float CursorRange;          // cursor is clamped to this radius
var float DeadZone;             // no selection change inside this radius
var float RingRadius;
var rotator LastRot;
var bool bHaveLastRot;

var Font LabelFont;

final function Dbg(string S)
{
    if (bDebugLog)
        Log("BQG client t=" $ ViewportOwner.Actor.Level.TimeSeconds $ ": " $ S);
}

final private function ModifyMenu()
{
    local UT2K4PlayerLoginMenu Menu;

    Menu = UT2K4PlayerLoginMenu(GUIController(ViewportOwner.Actor.Player.GUIController).FindPersistentMenuByName(UnrealPlayer(ViewportOwner.Actor).LoginMenuClass));
    if (Menu != none)
    {
        Menu.c_Main.AddTab(MenuName, string(class'BQGBindPanel'),, MenuHelp);
        bMenuModified = true;
    }
}

// The server throws the grenade, so the owning client never runs its own fire
// animation. The server bumps BQGThrowSync.ThrowSeq at the throw, and the client
// plays the fire animation when that counter changes.
function WatchQuickThrow()
{
    local PlayerController PC;
    local BQGThrowSync S;
    local BallisticHandGrenade G;
    local float Now;

    PC = ViewportOwner.Actor;
    Now = PC.Level.TimeSeconds;
    if (ThrowSync == None || ThrowSync.bDeleteMe)
    {
        ThrowSync = None;
        if (Now < NextSyncSearch)
            return;
        NextSyncSearch = Now + 0.1;
        foreach PC.DynamicActors(class'BQGThrowSync', S)
        {
            if (S.Thrower == PC)
            {
                ThrowSync = S;
                LastThrowSeq = S.ThrowSeq;
                break;
            }
        }
        return;
    }

    if (ThrowSync.ThrowSeq != LastThrowSeq)
    {
        LastThrowSeq = ThrowSync.ThrowSeq;
        bThrowAnimPending = true;
        ThrowAnimExpire = Now + 2.0;
        bRestoreReady = true;
        RestoreExpire = Now + 3.0;
    }

    if (!bThrowAnimPending)
        return;

    // The grenade may still be coming up when the throw happens, so wait until it is ready
    if (PC.Pawn != None)
        G = BallisticHandGrenade(PC.Pawn.Weapon);
    if (G != None && G.ClientState == WS_ReadyToFire)
    {
        Dbg("server throw, playing fire anim");
        bThrowAnimPending = false;
        G.BFireMode[0].PlayFireAnimations();
    }
    else if (Now > ThrowAnimExpire)
    {
        Dbg("throw anim expired without grenade ready");
        bThrowAnimPending = false;
    }
}

// Switches back to the weapon held before the quick key. Waits for the server throw
// and its fire animation, and retries each tick because the grenade refuses PutDown
// while it is still firing.
function UpdateRestore()
{
    local Pawn P;
    local float Now;

    if (!bRestoreWanted || bQuickDown || ViewportOwner.Actor == None)
        return;

    P = ViewportOwner.Actor.Pawn;
    Now = ViewportOwner.Actor.Level.TimeSeconds;
    if (P == None || PrevWeapon == None || PrevWeapon.Owner != P || Now > RestoreExpire)
    {
        Dbg("restore ended prev=" $ PrevWeapon $ " owner=" $ PrevWeapon.Owner $ " expired=" $ (Now > RestoreExpire));
        bRestoreWanted = false;
        return;
    }
    if (P.Weapon == PrevWeapon)
    {
        Dbg("restore not needed, already holding previous weapon");
        bRestoreWanted = false;
        return;
    }
    if (!bRestoreReady || bThrowAnimPending)
        return;

    Dbg("restore to " $ PrevWeapon);
    P.PendingWeapon = PrevWeapon;
    if (P.Weapon == None)
        P.ChangedWeapon();
    else
        P.Weapon.PutDown();
}

function Tick(float DeltaTime)
{
    if (!bMenuModified)
        ModifyMenu();

    WatchQuickThrow();
    UpdateRestore();

    if (bQuickDown)
    {
        HeldTime += DeltaTime;
        if (!bCookSent && HeldTime >= CookDelay)
        {
            bCookSent = true;
            SendQuick("BQGCook");
        }
    }

    if (bWheelOpen)
        UpdateWheel();

    Super.Tick(DeltaTime);
}

function SendQuick(string Cmd)
{
    Dbg("send " $ Cmd $ " class=" $ class'BQGInteraction'.default.QuickClass);
    ViewportOwner.Actor.ConsoleCommand("mutate " $ Cmd $ " " $ class'BQGInteraction'.default.QuickClass);
}

// Selects the quick throw grenade on the client the way Pawn.SwitchWeapon does.
// The server only changes weapon through replication, so without this the
// grenade is never brought up on the client and its throw animation never plays.
function SelectQuickGrenade()
{
    local Pawn P;
    local Inventory Inv;
    local BallisticHandGrenade G;
    local string Want;

    P = ViewportOwner.Actor.Pawn;
    Want = class'BQGInteraction'.default.QuickClass;
    for (Inv = P.Inventory; Inv != None; Inv = Inv.Inventory)
    {
        G = BallisticHandGrenade(Inv);
        if (G != None && G.AmmoAmount(0) >= 1 && (Want == "" || string(G.Class.Name) ~= Want))
            break;
        G = None;
    }
    if (G == None || P.Weapon == G)
        return;

    Dbg("select " $ G $ " weapon=" $ P.Weapon $ " pending=" $ P.PendingWeapon);
    P.PendingWeapon = G;
    if (P.Weapon == None)
        P.ChangedWeapon();
    else
        P.Weapon.PutDown();
}

function bool KeyEvent(out EInputKey Key, out EInputAction Action, float Delta)
{
    if (ViewportOwner.Console != none && ViewportOwner.Console.bTyping)
        return Super.KeyEvent(Key, Action, Delta);

    if (class'BQGInteraction'.default.QuickKey != IK_None && Key == class'BQGInteraction'.default.QuickKey)
    {
        Dbg("quick key action=" $ Action $ " pawn=" $ (ViewportOwner.Actor.Pawn != None) $ " down=" $ bQuickDown);
        if (Action == IST_Press && !bQuickDown && ViewportOwner.Actor.Pawn != None)
        {
            bQuickDown = true;
            bCookSent = false;
            HeldTime = 0;
            // Remember the weapon to return to, unless a previous restore is still pending
            if (!bRestoreWanted && ViewportOwner.Actor.Pawn.Weapon != None
                && BallisticHandGrenade(ViewportOwner.Actor.Pawn.Weapon) == None)
                PrevWeapon = ViewportOwner.Actor.Pawn.Weapon;
            bRestoreWanted = false;
            bRestoreReady = false;
            // The server starts its switch now too, so its throw waits for the grenade to be up
            SendQuick("BQGPrepare");
            SelectQuickGrenade();
        }
        else if (Action == IST_Release && bQuickDown)
        {
            bQuickDown = false;
            Dbg("release prev=" $ PrevWeapon $ " weapon=" $ ViewportOwner.Actor.Pawn.Weapon);
            SendQuick("BQGRelease");
            bRestoreWanted = true;
            RestoreExpire = ViewportOwner.Actor.Level.TimeSeconds + 6.0;
        }
        return true;
    }

    if (class'BQGInteraction'.default.WheelKey != IK_None && Key == class'BQGInteraction'.default.WheelKey)
    {
        if (Action == IST_Press && !bWheelOpen)
            OpenWheel();
        else if (Action == IST_Release && bWheelOpen)
            CloseWheel();
        return true;
    }

    return Super.KeyEvent(Key, Action, Delta);
}

// Slices are the grenade weapons in inventory that still have ammo
function BuildSlices()
{
    local Inventory Inv;
    local BallisticHandGrenade G;
    local string cn;

    NumSlices = 0;
    if (ViewportOwner.Actor.Pawn == None)
        return;

    for (Inv = ViewportOwner.Actor.Pawn.Inventory; Inv != None && NumSlices < MaxSlices; Inv = Inv.Inventory)
    {
        G = BallisticHandGrenade(Inv);
        if (G == None || G.AmmoAmount(0) < 1)
            continue;

        cn = string(G.Class.Name);
        SliceClass[NumSlices] = cn;
        SliceName[NumSlices] = G.ItemName;
        if (SliceName[NumSlices] == "")
            SliceName[NumSlices] = cn;
        SliceCount[NumSlices] = G.AmmoAmount(0);
        NumSlices++;
    }
}

function OpenWheel()
{
    BuildSlices();
    if (NumSlices < 1)
    {
        ViewportOwner.Actor.ClientMessage("No grenades in inventory");
        return;
    }
    bWheelOpen = true;
    Selected = -1;
    CursorX = 0;
    CursorY = 0;
    bHaveLastRot = false;
}

function CloseWheel()
{
    bWheelOpen = false;
    if (Selected < 0 || Selected >= NumSlices)
        return;

    class'BQGInteraction'.default.QuickClass = SliceClass[Selected];
    class'BQGInteraction'.static.StaticSaveConfig();
    ViewportOwner.Actor.ClientMessage("Quick throw: " $ SliceName[Selected]);
}

function UpdateWheel()
{
    local rotator R;
    local int dYaw, dPitch;
    local float L, A, Slice;

    if (ViewportOwner.Actor == None)
        return;

    R = ViewportOwner.Actor.Rotation;
    if (bHaveLastRot)
    {
        dYaw = WrapAngle(R.Yaw - LastRot.Yaw);
        dPitch = WrapAngle(R.Pitch - LastRot.Pitch);
        CursorX += dYaw * TurnSens;
        CursorY -= dPitch * TurnSens;
    }
    LastRot = R;
    bHaveLastRot = true;

    L = sqrt(CursorX * CursorX + CursorY * CursorY);
    if (L > CursorRange)
    {
        CursorX *= CursorRange / L;
        CursorY *= CursorRange / L;
        L = CursorRange;
    }
    if (L < DeadZone)
        return;

    // Clockwise angle from straight up, in radians
    A = Atan(CursorX, -CursorY);
    if (A < 0)
        A += BQG_TAU;

    Slice = BQG_TAU / NumSlices;
    Selected = int((A + Slice * 0.5) / Slice) % NumSlices;
}

static function int WrapAngle(int A)
{
    while (A > 32768)
        A -= 65536;
    while (A < -32768)
        A += 65536;
    return A;
}

function PostRender(Canvas C)
{
    local int i, Idx;
    local float Ang, Slice, PX, PY, XL, YL, DirX, DirY;
    local string Txt;

    if (!bWheelOpen || NumSlices < 1)
        return;

    if (LabelFont == None)
        LabelFont = Font(DynamicLoadObject("UT2003Fonts.jFontSmall", class'Font'));
    C.Font = LabelFont;

    Slice = BQG_TAU / NumSlices;
    for (i = 0; i < NumSlices; i++)
    {
        Ang = i * Slice;
        DirX = Sin(Ang);
        DirY = -Cos(Ang);

        // One line per slice, placed outside the ring and anchored away from the centre
        Txt = SliceName[i] $ "  x" $ SliceCount[i];
        C.TextSize(Txt, XL, YL);
        PX = C.ClipX * 0.5 + DirX * RingRadius;
        PY = C.ClipY * 0.5 + DirY * RingRadius;
        if (DirX < -0.3)
            PX -= XL;
        else if (DirX <= 0.3)
            PX -= XL * 0.5;
        if (DirY < -0.3)
            PY -= YL;
        else if (DirY <= 0.3)
            PY -= YL * 0.5;

        if (i == Selected)
            C.SetDrawColor(255, 200, 0, 255);
        else
            C.SetDrawColor(255, 255, 255, 255);
        C.SetPos(PX, PY);
        C.DrawText(Txt);
    }

    // Selected slice name in the middle, and the current quick throw type
    C.SetDrawColor(255, 255, 255, 255);
    Idx = Selected;
    if (Idx >= 0)
        Txt = SliceName[Idx];
    else
        Txt = "Turn to select";
    C.TextSize(Txt, XL, YL);
    C.SetPos(C.ClipX * 0.5 - XL * 0.5, C.ClipY * 0.5 - YL * 0.5);
    C.DrawText(Txt);

    Txt = "+";
    C.TextSize(Txt, XL, YL);
    C.SetPos(C.ClipX * 0.5 + CursorX - XL * 0.5, C.ClipY * 0.5 + CursorY - YL * 0.5);
    C.SetDrawColor(255, 80, 80, 255);
    C.DrawText(Txt);
}

event NotifyLevelChange()
{
    local UT2K4PlayerLoginMenu LoginMenu;

    foreach AllObjects(class'UT2K4PlayerLoginMenu', LoginMenu)
    {
        LoginMenu.c_Main.RemoveTab(MenuName);
    }

    Master.RemoveInteraction(self);
}

defaultproperties
{
    QuickKey=IK_G
    WheelKey=IK_H
    bDebugLog=True
    MenuName="Grenade Binds"
    MenuHelp="Quick throw key and grenade wheel key. Client only."
    CookDelay=0.25
    TurnSens=0.1
    CursorRange=150
    DeadZone=25
    RingRadius=170
    bRequiresTick=True
    bVisible=True
}
