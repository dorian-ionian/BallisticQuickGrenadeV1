class BQGBindPanel extends MidGamePanel
   dependsOn(Interactions);

var automated BQGKeyBindEdit e_Quick;
var automated BQGKeyBindEdit e_Wheel;

var automated GUILabel l_Quick;
var automated GUILabel l_Wheel;

var string QuickText, WheelText;
var bool bReady;

function InitComponent(GUIController InController, GUIComponent InOwner)
{
   bReady = false;

   e_Quick.KeyCode = class'BQGInteraction'.default.QuickKey;
   e_Wheel.KeyCode = class'BQGInteraction'.default.WheelKey;

   l_Quick.Caption = QuickText;
   l_Wheel.Caption = WheelText;

   Super.InitComponent(InController, InOwner);
   bReady = true;
}

function AnyKeyChanged(byte keyCode)
{
   SaveAll();
}

final private function SaveAll()
{
   if (!bReady)
      return;

   class'BQGInteraction'.default.QuickKey = EInputKey(e_Quick.KeyCode);
   class'BQGInteraction'.default.WheelKey = EInputKey(e_Wheel.KeyCode);

   class'BQGInteraction'.static.StaticSaveConfig();
}

defaultproperties
{
   QuickText="Quick Throw Key (tap throws, hold cooks)"
   WheelText="Grenade Wheel Key"

   Begin Object Class=GUILabel Name=QuickLabel
      TextColor=(B=255,G=255,R=255)
      WinTop=0.100000
      WinLeft=0.030000
      WinWidth=0.450000
      WinHeight=0.040000
   End Object
   l_Quick=GUILabel'BallisticQuickGrenadeV1.BQGBindPanel.QuickLabel'

   Begin Object Class=BQGKeyBindEdit Name=QuickEdit
      OnKeyChanged=BQGBindPanel.AnyKeyChanged
      WinTop=0.100000
      WinLeft=0.520000
      WinWidth=0.180000
      WinHeight=0.040000
      OnActivate=QuickEdit.InternalActivate
      OnDeActivate=QuickEdit.InternalDeactivate
      OnClick=QuickEdit.MouseClick
      OnKeyType=QuickEdit.InternalOnKeyType
      OnKeyEvent=QuickEdit.InternalOnKeyEvent
   End Object
   e_Quick=BQGKeyBindEdit'BallisticQuickGrenadeV1.BQGBindPanel.QuickEdit'

   Begin Object Class=GUILabel Name=WheelLabel
      TextColor=(B=255,G=255,R=255)
      WinTop=0.190000
      WinLeft=0.030000
      WinWidth=0.450000
      WinHeight=0.040000
   End Object
   l_Wheel=GUILabel'BallisticQuickGrenadeV1.BQGBindPanel.WheelLabel'

   Begin Object Class=BQGKeyBindEdit Name=WheelEdit
      OnKeyChanged=BQGBindPanel.AnyKeyChanged
      WinTop=0.190000
      WinLeft=0.520000
      WinWidth=0.180000
      WinHeight=0.040000
      OnActivate=WheelEdit.InternalActivate
      OnDeActivate=WheelEdit.InternalDeactivate
      OnClick=WheelEdit.MouseClick
      OnKeyType=WheelEdit.InternalOnKeyType
      OnKeyEvent=WheelEdit.InternalOnKeyEvent
   End Object
   e_Wheel=BQGKeyBindEdit'BallisticQuickGrenadeV1.BQGBindPanel.WheelEdit'
}
