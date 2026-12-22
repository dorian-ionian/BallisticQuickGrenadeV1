//-----------------------------------------------------------
// Replicated throw counter for one player. The server bumps
// ThrowSeq in the same frame it throws, so the owning client
// can play the throw animation at the moment of the toss.
//-----------------------------------------------------------
class BQGThrowSync extends Info;

var PlayerController Thrower;
var byte ThrowSeq;

replication
{
    reliable if (Role == ROLE_Authority)
        Thrower, ThrowSeq;
}

defaultproperties
{
    bAlwaysRelevant=True
    RemoteRole=ROLE_SimulatedProxy
}
