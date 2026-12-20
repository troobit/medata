import Foundation

/// What set an Apple Health read or a LibreLinkUp fetch going, as the `glucose` log lines name it
/// (glucose task 19). The phone checks count reads and fetches by it.
public enum ReadTrigger: String, Sendable {
    /// The app was launched, in the foreground or the background.
    case launch
    /// The app's scene became active.
    case appOpen
    /// The background refresh task ran (5.3).
    case backgroundTask
    /// The user selected the `cgm` connection (5.8).
    case select
    /// The user connected the source.
    case connect
    /// LibreLinkUp's own foreground task, at the gate's next opening (5.3).
    case foreground
    /// Apple Health's observer query, in the foreground or on a background wake (4.2).
    case observer
    /// Protected data became available: the phone was unlocked (4.3).
    case protectedData
    /// A widget's timeline build (11.5).
    case widget
}
