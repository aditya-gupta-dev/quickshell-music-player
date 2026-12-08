pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Wayland

/**
 * Music picker dropdown under the bar's Media widget.
 *  - Home: play/pause + recently played + "Open file" + entry to YouTube
 *  - YouTube: yt-dlp search (or direct link) → pick quality → download into ~/Music/YouTube
 */
Item {
    id: root

    property Item anchorItem
    property bool open: false
    signal closeRequested()

    readonly property real cardWidth: 420
    readonly property real pageHeight: 460
    readonly property bool barAtBottom: !Config.options.bar.vertical && Config.options.bar.bottom
    readonly property MprisPlayer activePlayer: MprisController.activePlayer
    // Touch the services at load so history tracking starts right away
    readonly property int librarySize: MusicLibrary.library.length

    // Navigation
    property string page: "home" // "home" | "youtube"
    property var ytSelected: null // YouTube entry whose quality options are shown
    property var ytOption: null   // chosen preset or stream

    // 0 = closed, 1 = fully open. Drives the reveal; the window outlives `open` until this hits 0.
    property real progress: open ? 1 : 0
    Behavior on progress {
        NumberAnimation {
            duration: root.open ? Appearance.animation.elementMoveEnter.duration : Appearance.animation.elementMoveExit.duration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.open ? Appearance.animationCurves.emphasizedDecel : Appearance.animationCurves.emphasizedAccel
        }
    }

    // Horizontal centre of the anchor in bar-window coordinates, captured on open
    property real anchorCenterX: 0
    function updateAnchor() {
        if (root.anchorItem)
            root.anchorCenterX = root.anchorItem.mapToItem(null, root.anchorItem.width / 2, 0).x;
    }

    onOpenChanged: {
        root.errorTitle = "";
        if (open) {
            root.updateAnchor();
            root.page = MusicLibrary.pickerPage;
            MusicLibrary.pickerPage = "home";
            root.ytSelected = null;
            MusicLibrary.rescan();
        }
    }

    function playAndClose(fn) {
        fn();
        root.closeRequested();
    }

    // Play actions: the service checks the file first, so close only once playback really starts
    function play(fn) {
        root.errorTitle = "";
        fn();
    }

    property string errorTitle: ""
    property string errorMessage: ""
    Connections {
        target: MusicLibrary
        function onPlayStarted() {
            if (root.open)
                root.closeRequested();
        }
        function onPlayFailed(path, title, reason) {
            root.errorTitle = title ? Translation.tr("Can't play “%1”").arg(title) : Translation.tr("Can't play music");
            root.errorMessage = path ? `${reason}\n${Translation.tr("Removed from Recent.")}` : reason;
            errorHideTimer.restart();
        }
    }
    Timer {
        id: errorHideTimer
        interval: 7000
        onTriggered: root.errorTitle = ""
    }

    function goBack() {
        if (root.ytSelected)
            root.ytSelected = null;
        else if (root.page === "youtube")
            root.page = "home";
        else
            root.closeRequested();
    }

    function selectEntry(entry) {
        root.ytSelected = entry;
        root.ytOption = YtMusic.presets[0];
        YtMusic.fetchFormats(entry.id);
    }

    // ── Small reusable pieces ──────────────────────────────────────────────
    component IconButton: RippleButton {
        id: iconButton
        property string iconName
        property real size: 36
        property color iconColor: Appearance.colors.colOnSecondaryContainer
        property string tooltip: ""
        implicitWidth: size
        implicitHeight: size
        buttonRadius: Appearance.rounding.full
        colBackground: Appearance.colors.colSecondaryContainer
        colBackgroundHover: Appearance.colors.colSecondaryContainerHover
        colRipple: Appearance.colors.colSecondaryContainerActive
        contentItem: MaterialSymbol {
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: iconButton.iconName
            iconSize: Math.round(iconButton.size * 0.5)
            color: iconButton.iconColor
        }
        StyledToolTip {
            visible: iconButton.tooltip.length > 0 && iconButton.hovered
            text: iconButton.tooltip
        }
    }

    component PillButton: RippleButton {
        id: pill
        property string iconName
        property string label
        implicitHeight: 32
        implicitWidth: pillRow.implicitWidth + 24
        buttonRadius: Appearance.rounding.full
        colBackground: Appearance.colors.colSecondaryContainer
        colBackgroundHover: Appearance.colors.colSecondaryContainerHover
        colRipple: Appearance.colors.colSecondaryContainerActive
        contentItem: Item {
            RowLayout {
                id: pillRow
                anchors.centerIn: parent
                spacing: 6
                MaterialSymbol {
                    text: pill.iconName
                    iconSize: 18
                    color: Appearance.colors.colOnSecondaryContainer
                }
                StyledText {
                    text: pill.label
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnSecondaryContainer
                }
            }
        }
    }

    component Thumbnail: Rectangle {
        id: thumb
        property string videoId
        property string durationText: ""
        color: Appearance.colors.colLayer2
        radius: Appearance.rounding.verysmall
        layer.enabled: true
        layer.effect: OpacityMask {
            maskSource: Rectangle {
                width: thumb.width
                height: thumb.height
                radius: thumb.radius
            }
        }
        MaterialSymbol {
            anchors.centerIn: parent
            visible: thumbImage.status !== Image.Ready
            text: "music_video"
            iconSize: 20
            color: Appearance.colors.colSubtext
        }
        Image {
            id: thumbImage
            anchors.fill: parent
            source: thumb.videoId ? YtMusic.thumbnailUrl(thumb.videoId) : ""
            sourceSize.width: thumb.width * 2
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: true
        }
        Rectangle {
            visible: thumb.durationText.length > 0
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 3
            radius: 4
            color: "#cc000000"
            implicitWidth: durationLabel.implicitWidth + 8
            implicitHeight: durationLabel.implicitHeight + 2
            StyledText {
                id: durationLabel
                anchors.centerIn: parent
                text: thumb.durationText
                font.pixelSize: Appearance.font.pixelSize.smallest
                color: "white"
            }
        }
    }

    component OptionRow: RippleButton {
        id: optionRow
        property var option
        property string title
        property string subtitle
        property bool selected: root.ytOption !== null && root.ytOption.key === option?.key && root.ytOption.formatId === option?.formatId
        Layout.fillWidth: true
        implicitHeight: 44
        buttonRadius: Appearance.rounding.verysmall
        toggled: selected
        colBackgroundToggled: Appearance.colors.colSecondaryContainer
        colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
        colRippleToggled: Appearance.colors.colSecondaryContainerActive
        onClicked: root.ytOption = option
        contentItem: RowLayout {
            spacing: 10
            MaterialSymbol {
                Layout.leftMargin: 6
                text: optionRow.selected ? "radio_button_checked" : "radio_button_unchecked"
                iconSize: 20
                fill: optionRow.selected ? 1 : 0
                color: optionRow.selected ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                StyledText {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: optionRow.title
                    color: optionRow.selected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer1
                    font.pixelSize: Appearance.font.pixelSize.small
                }
                StyledText {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: optionRow.subtitle
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smallest
                }
            }
        }
    }

    Loader {
        active: root.open || root.progress > 0.001

        sourceComponent: PanelWindow {
            id: popupWindow
            color: "transparent"
            screen: root.QsWindow.window?.screen ?? null

            anchors.left: true
            anchors.top: !root.barAtBottom
            anchors.bottom: root.barAtBottom

            implicitWidth: root.cardWidth + Appearance.sizes.elevationMargin * 2
            implicitHeight: card.fullHeight + Appearance.sizes.elevationMargin * 2

            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0
            WlrLayershell.namespace: "quickshell:musicPicker"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

            margins {
                left: Math.max(0, root.anchorCenterX - popupWindow.implicitWidth / 2)
                top: Appearance.sizes.barHeight - Appearance.sizes.elevationMargin / 2
                bottom: Appearance.sizes.barHeight - Appearance.sizes.elevationMargin / 2
            }

            mask: Region {
                item: card
            }

            Component.onCompleted: GlobalFocusGrab.addDismissable(popupWindow)
            Component.onDestruction: GlobalFocusGrab.removeDismissable(popupWindow)
            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    root.closeRequested();
                }
            }

            StyledRectangularShadow {
                target: card
                opacity: root.progress
            }

            Rectangle {
                id: card
                readonly property real padding: 12
                readonly property real fullHeight: root.pageHeight + padding * 2

                x: Appearance.sizes.elevationMargin
                width: root.cardWidth
                // Drop-down reveal: grow from the bar edge
                height: Math.max(1, fullHeight * (0.35 + 0.65 * root.progress))
                y: root.barAtBottom ? (popupWindow.height - Appearance.sizes.elevationMargin - height) : Appearance.sizes.elevationMargin
                opacity: Math.min(1, root.progress * 1.6)
                clip: true

                color: Appearance.m3colors.m3surfaceContainer
                radius: Appearance.rounding.normal
                border.width: 1
                border.color: Appearance.colors.colLayer0Border

                focus: true
                Keys.onEscapePressed: root.goBack()

                Item {
                    id: pages
                    x: card.padding
                    width: card.width - card.padding * 2
                    height: root.pageHeight
                    y: root.barAtBottom ? (card.height - card.padding - height) : card.padding
                    opacity: Math.max(0, root.progress * 1.4 - 0.4)
                    clip: true
                    transform: Translate {
                        y: (1 - root.progress) * (root.barAtBottom ? 12 : -12)
                    }

                    // 0 = home, 1 = youtube; pages slide horizontally
                    property real pageOffset: root.page === "youtube" ? 1 : 0
                    Behavior on pageOffset {
                        animation: Appearance.animation.elementMove.numberAnimation.createObject(this)
                    }

                    // Error banner (missing / unreadable / broken file)
                    Rectangle {
                        id: errorBanner
                        z: 10
                        readonly property bool shown: root.errorTitle.length > 0
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: shown ? 6 : -height - 10
                        Behavior on anchors.bottomMargin {
                            animation: Appearance.animation.elementMove.numberAnimation.createObject(this)
                        }
                        opacity: shown ? 1 : 0
                        Behavior on opacity {
                            animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                        }
                        visible: opacity > 0
                        implicitHeight: errorRow.implicitHeight + 20
                        radius: Appearance.rounding.small
                        color: Appearance.colors.colErrorContainer

                        MouseArea { // swallow clicks so they don't hit the list below
                            anchors.fill: parent
                            hoverEnabled: true
                            onContainsMouseChanged: containsMouse ? errorHideTimer.stop() : errorHideTimer.restart()
                        }

                        RowLayout {
                            id: errorRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 12
                            anchors.rightMargin: 6
                            spacing: 10
                            MaterialSymbol {
                                Layout.alignment: Qt.AlignTop
                                text: "error"
                                fill: 1
                                iconSize: 22
                                color: Appearance.m3colors.m3onErrorContainer
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                StyledText {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: root.errorTitle
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.m3colors.m3onErrorContainer
                                }
                                StyledText {
                                    Layout.fillWidth: true
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 4
                                    elide: Text.ElideRight
                                    text: root.errorMessage
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.m3colors.m3onErrorContainer
                                    opacity: 0.85
                                }
                            }
                            IconButton {
                                Layout.alignment: Qt.AlignTop
                                size: 30
                                iconName: "close"
                                colBackground: ColorUtils.transparentize(Appearance.colors.colErrorContainer, 1)
                                colBackgroundHover: Appearance.colors.colErrorContainerHover
                                colRipple: Appearance.colors.colErrorContainerActive
                                iconColor: Appearance.m3colors.m3onErrorContainer
                                onClicked: root.errorTitle = ""
                            }
                        }
                    }

                    // ════════════════════════ HOME ════════════════════════
                    ColumnLayout {
                        id: homePage
                        width: pages.width
                        height: pages.height
                        x: -pages.pageOffset * (pages.width + 24)
                        visible: pages.pageOffset < 0.999
                        spacing: 10

                        // Header: big play/pause + text + shuffle
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12

                            RippleButton {
                                id: playButton
                                readonly property bool controlsPlayer: root.activePlayer !== null
                                implicitWidth: 56
                                implicitHeight: 56
                                buttonRadius: (playButton.down || root.activePlayer?.isPlaying) ? Appearance.rounding.normal : Appearance.rounding.large
                                colBackground: Appearance.colors.colPrimary
                                colBackgroundHover: Appearance.colors.colPrimaryHover
                                colRipple: Appearance.colors.colPrimaryActive
                                enabled: controlsPlayer || MusicLibrary.library.length > 0
                                Behavior on buttonRadius {
                                    animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                                }
                                onClicked: {
                                    if (controlsPlayer)
                                        root.activePlayer.togglePlaying();
                                    else
                                        root.play(() => MusicLibrary.resumeLast());
                                }
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: root.activePlayer?.isPlaying ? "pause" : "play_arrow"
                                    fill: 1
                                    iconSize: 32
                                    color: Appearance.colors.colOnPrimary
                                }
                                StyledToolTip {
                                    text: playButton.controlsPlayer ? Translation.tr("Play / pause") : MusicLibrary.history.length > 0 ? Translation.tr("Play last song") : Translation.tr("Shuffle ~/Music")
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                StyledText {
                                    Layout.fillWidth: true
                                    text: root.activePlayer ? Translation.tr("Now playing") : Translation.tr("Start listening")
                                    font.pixelSize: Appearance.font.pixelSize.large
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    color: Appearance.colors.colSubtext
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    text: {
                                        if (root.activePlayer)
                                            return MusicLibrary.titleForPlayer(root.activePlayer);
                                        if (MusicLibrary.library.length === 0)
                                            return MusicLibrary.scanning ? Translation.tr("Scanning ~/Music…") : Translation.tr("No songs found in ~/Music");
                                        if (MusicLibrary.history.length > 0)
                                            return Translation.tr("Resume: %1").arg(MusicLibrary.history[0].title);
                                        return Translation.tr("Shuffle songs from ~/Music");
                                    }
                                }
                            }

                            IconButton {
                                iconName: "shuffle"
                                size: 40
                                tooltip: Translation.tr("Shuffle all")
                                enabled: MusicLibrary.library.length > 0
                                onClicked: root.play(() => MusicLibrary.shuffleAll())
                            }
                        }

                        // Recent header + actions
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            spacing: 6

                            MaterialSymbol {
                                text: "history"
                                iconSize: 18
                                color: Appearance.colors.colOnLayer1
                            }
                            StyledText {
                                text: Translation.tr("Recent")
                                font.pixelSize: Appearance.font.pixelSize.small
                                color: Appearance.colors.colOnLayer1
                            }
                            StyledText {
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                text: songList.count > 0 ? `· ${songList.count}` : ""
                            }

                            Item { Layout.fillWidth: true }

                            PillButton {
                                iconName: "smart_display"
                                label: YtMusic.activeDownloads > 0 ? `YouTube · ${YtMusic.activeDownloads}` : "YouTube"
                                onClicked: {
                                    root.page = "youtube";
                                    root.ytSelected = null;
                                }
                                StyledToolTip {
                                    text: Translation.tr("Search & download from YouTube")
                                }
                            }
                            PillButton {
                                iconName: "folder_open"
                                label: Translation.tr("Open file")
                                onClicked: root.playAndClose(() => MusicLibrary.pickFileAndPlay())
                                StyledToolTip {
                                    text: Translation.tr("Choose a music file to play")
                                }
                            }
                        }

                        // Recent list
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Appearance.rounding.small
                            color: Appearance.colors.colLayer1
                            clip: true

                            StyledListView {
                                id: songList
                                anchors.fill: parent
                                anchors.margins: 6
                                spacing: 2
                                popin: false
                                animateAppearance: false

                                readonly property var paths: MusicLibrary.history.map(item => item.path)
                                model: MusicLibrary.history

                                delegate: RippleButton {
                                    id: songItem
                                    required property var modelData
                                    required property int index
                                    width: songList.width
                                    implicitHeight: 48
                                    buttonRadius: Appearance.rounding.verysmall
                                    onClicked: root.play(() => MusicLibrary.playFrom(songItem.modelData.path, songList.paths))
                                    altAction: () => MusicLibrary.removeFromHistory(songItem.modelData.path)

                                    contentItem: RowLayout {
                                        spacing: 10

                                        Rectangle {
                                            Layout.leftMargin: 4
                                            implicitWidth: 34
                                            implicitHeight: 34
                                            radius: Appearance.rounding.verysmall
                                            color: songItem.hovered ? Appearance.colors.colPrimary : Appearance.colors.colSecondaryContainer
                                            Behavior on color {
                                                animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                                            }
                                            MaterialSymbol {
                                                anchors.centerIn: parent
                                                text: songItem.hovered ? "play_arrow" : "music_note"
                                                fill: 1
                                                iconSize: 20
                                                color: songItem.hovered ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            Layout.rightMargin: 6
                                            spacing: 0
                                            StyledText {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                text: songItem.modelData.title
                                                color: Appearance.colors.colOnLayer1
                                                font.pixelSize: Appearance.font.pixelSize.small
                                            }
                                            StyledText {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                color: Appearance.colors.colSubtext
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                text: {
                                                    const folder = MusicLibrary.folderOf(songItem.modelData.path);
                                                    if (!songItem.modelData.playedAt)
                                                        return folder;
                                                    return `${folder}${folder ? " • " : ""}${Qt.formatDateTime(new Date(songItem.modelData.playedAt), "MMM d, hh:mm")}`;
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            ColumnLayout {
                                anchors.centerIn: parent
                                visible: songList.count === 0
                                spacing: 4
                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: "history"
                                    iconSize: 40
                                    color: Appearance.colors.colSubtext
                                }
                                StyledText {
                                    Layout.alignment: Qt.AlignHCenter
                                    horizontalAlignment: Text.AlignHCenter
                                    color: Appearance.colors.colSubtext
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    text: Translation.tr("Nothing played yet\nHit play, open a file or grab one from YouTube")
                                }
                            }
                        }
                    }

                    // ═══════════════════════ YOUTUBE ══════════════════════
                    ColumnLayout {
                        id: ytPage
                        width: pages.width
                        height: pages.height
                        x: (1 - pages.pageOffset) * (pages.width + 24)
                        visible: pages.pageOffset > 0.001
                        spacing: 8

                        onVisibleChanged: if (visible && root.page === "youtube") searchField.forceActiveFocus()

                        // Search bar
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            IconButton {
                                iconName: "arrow_back"
                                tooltip: root.ytSelected ? Translation.tr("Back to results") : Translation.tr("Back")
                                onClicked: root.goBack()
                            }

                            ToolbarTextField {
                                id: searchField
                                Layout.fillWidth: true
                                Layout.fillHeight: false
                                implicitHeight: 36
                                leftPadding: 14
                                placeholderText: Translation.tr("Search YouTube or paste a link")
                                colBackground: Appearance.colors.colLayer1
                                onAccepted: {
                                    root.ytSelected = null;
                                    YtMusic.search(searchField.text);
                                }
                                Component.onCompleted: if (YtMusic.query.length > 0) text = YtMusic.query
                            }

                            IconButton {
                                iconName: "search"
                                tooltip: Translation.tr("Search")
                                colBackground: Appearance.colors.colPrimary
                                colBackgroundHover: Appearance.colors.colPrimaryHover
                                colRipple: Appearance.colors.colPrimaryActive
                                iconColor: Appearance.colors.colOnPrimary
                                onClicked: {
                                    root.ytSelected = null;
                                    YtMusic.search(searchField.text);
                                }
                            }
                        }

                        // Results / quality picker area
                        Rectangle {
                            id: ytContent
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: Appearance.rounding.small
                            color: Appearance.colors.colLayer1
                            clip: true

                            property real detailOffset: root.ytSelected ? 1 : 0
                            Behavior on detailOffset {
                                animation: Appearance.animation.elementMove.numberAnimation.createObject(this)
                            }

                            // ── Results ──
                            Item {
                                width: ytContent.width
                                height: ytContent.height
                                x: -ytContent.detailOffset * ytContent.width
                                visible: ytContent.detailOffset < 0.999

                                StyledIndeterminateProgressBar {
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.margins: 8
                                    visible: YtMusic.searching
                                }

                                StyledListView {
                                    id: resultList
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    anchors.topMargin: YtMusic.searching ? 16 : 6
                                    spacing: 2
                                    popin: false
                                    animateAppearance: false
                                    cacheBuffer: 200

                                    model: ScriptModel {
                                        values: YtMusic.results
                                    }

                                    delegate: RippleButton {
                                        id: resultItem
                                        required property var modelData
                                        width: resultList.width
                                        implicitHeight: 64
                                        buttonRadius: Appearance.rounding.verysmall
                                        onClicked: root.selectEntry(resultItem.modelData)

                                        contentItem: RowLayout {
                                            spacing: 10
                                            Thumbnail {
                                                Layout.leftMargin: 2
                                                implicitWidth: 96
                                                implicitHeight: 54
                                                videoId: resultItem.modelData.id
                                                durationText: YtMusic.formatDuration(resultItem.modelData.duration)
                                            }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.rightMargin: 6
                                                spacing: 2
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    text: resultItem.modelData.title
                                                    wrapMode: Text.Wrap
                                                    maximumLineCount: 2
                                                    elide: Text.ElideRight
                                                    color: Appearance.colors.colOnLayer1
                                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                                }
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    elide: Text.ElideRight
                                                    color: Appearance.colors.colSubtext
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    text: [resultItem.modelData.channel, resultItem.modelData.views ? Translation.tr("%1 views").arg(YtMusic.formatCount(resultItem.modelData.views)) : ""].filter(s => s).join(" • ")
                                                }
                                            }
                                        }
                                    }
                                }

                                // Empty / error state
                                ColumnLayout {
                                    anchors.centerIn: parent
                                    width: parent.width - 40
                                    visible: resultList.count === 0 && !YtMusic.searching
                                    spacing: 4
                                    MaterialSymbol {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: YtMusic.searchError ? "error" : YtMusic.query ? "search_off" : "smart_display"
                                        iconSize: 40
                                        color: Appearance.colors.colSubtext
                                    }
                                    StyledText {
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.Wrap
                                        maximumLineCount: 4
                                        elide: Text.ElideRight
                                        color: Appearance.colors.colSubtext
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        text: YtMusic.searchError ? YtMusic.searchError : YtMusic.query ? Translation.tr("No results") : Translation.tr("Search for a song, or paste a YouTube link.\nDownloads go to ~/Music/YouTube")
                                    }
                                }
                            }

                            // ── Quality picker ──
                            ColumnLayout {
                                id: detailPage
                                width: ytContent.width - 16
                                height: ytContent.height - 16
                                x: 8 + (1 - ytContent.detailOffset) * ytContent.width
                                y: 8
                                visible: ytContent.detailOffset > 0.001
                                spacing: 8

                                readonly property var entry: root.ytSelected
                                readonly property var streams: entry ? (YtMusic.formatCache[entry.id] ?? []) : []
                                readonly property bool streamsLoading: entry !== null && YtMusic.formatCache[entry?.id] === undefined && YtMusic.formatsError.length === 0

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10
                                    Thumbnail {
                                        implicitWidth: 112
                                        implicitHeight: 63
                                        videoId: detailPage.entry?.id ?? ""
                                        durationText: YtMusic.formatDuration(detailPage.entry?.duration ?? 0)
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        StyledText {
                                            Layout.fillWidth: true
                                            text: detailPage.entry?.title ?? ""
                                            wrapMode: Text.Wrap
                                            maximumLineCount: 2
                                            elide: Text.ElideRight
                                            color: Appearance.colors.colOnLayer1
                                            font.pixelSize: Appearance.font.pixelSize.small
                                        }
                                        StyledText {
                                            Layout.fillWidth: true
                                            elide: Text.ElideRight
                                            text: detailPage.entry?.channel ?? ""
                                            color: Appearance.colors.colSubtext
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                        }
                                    }
                                }

                                StyledFlickable {
                                    id: optionsFlick
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    contentHeight: optionsColumn.implicitHeight
                                    clip: true

                                    ColumnLayout {
                                        id: optionsColumn
                                        width: optionsFlick.width
                                        spacing: 2

                                        StyledText {
                                            Layout.leftMargin: 4
                                            text: Translation.tr("Quality")
                                            color: Appearance.colors.colSubtext
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                        }
                                        Repeater {
                                            model: YtMusic.presets
                                            delegate: OptionRow {
                                                required property var modelData
                                                option: modelData
                                                title: modelData.label
                                                subtitle: modelData.detail
                                            }
                                        }

                                        RowLayout {
                                            Layout.topMargin: 6
                                            Layout.leftMargin: 4
                                            spacing: 6
                                            StyledText {
                                                text: Translation.tr("Exact streams")
                                                color: Appearance.colors.colSubtext
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                            }
                                            StyledText {
                                                visible: detailPage.streamsLoading
                                                text: Translation.tr("· loading…")
                                                color: Appearance.colors.colSubtext
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                            }
                                        }
                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.leftMargin: 4
                                            visible: YtMusic.formatsError.length > 0 && YtMusic.formatsFor === (detailPage.entry?.id ?? "")
                                            wrapMode: Text.Wrap
                                            text: YtMusic.formatsError
                                            color: Appearance.m3colors.m3error
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                        }
                                        Repeater {
                                            model: detailPage.streams
                                            delegate: OptionRow {
                                                required property var modelData
                                                option: ({ "label": `${modelData.codec.toUpperCase()} ${modelData.abr} kbps`, "formatId": modelData.id, "key": modelData.id })
                                                selected: root.ytOption?.formatId === modelData.id
                                                title: `${modelData.codec.toUpperCase()} · ${modelData.abr} kbps · ${modelData.ext}`
                                                subtitle: [modelData.asr ? `${(modelData.asr / 1000).toFixed(1)} kHz` : "", YtMusic.formatSize(modelData.size), modelData.note, `#${modelData.id}`].filter(s => s).join(" · ")
                                            }
                                        }
                                    }
                                }

                                RippleButton {
                                    id: downloadButton
                                    Layout.fillWidth: true
                                    implicitHeight: 40
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: Appearance.colors.colPrimary
                                    colBackgroundHover: Appearance.colors.colPrimaryHover
                                    colRipple: Appearance.colors.colPrimaryActive
                                    enabled: root.ytOption !== null && detailPage.entry !== null
                                    onClicked: {
                                        YtMusic.download(detailPage.entry, root.ytOption);
                                        root.ytSelected = null;
                                    }
                                    contentItem: Item {
                                        RowLayout {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            MaterialSymbol {
                                                text: "download"
                                                iconSize: 20
                                                color: Appearance.colors.colOnPrimary
                                            }
                                            StyledText {
                                                text: root.ytOption ? Translation.tr("Download · %1").arg(root.ytOption.label) : Translation.tr("Download")
                                                font.pixelSize: Appearance.font.pixelSize.small
                                                color: Appearance.colors.colOnPrimary
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Downloads
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: YtMusic.downloads.length > 0
                            spacing: 4

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.leftMargin: 4
                                MaterialSymbol {
                                    text: "download"
                                    iconSize: 18
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    Layout.fillWidth: true
                                    text: Translation.tr("Downloads")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnLayer1
                                }
                                RippleButton {
                                    visible: YtMusic.downloads.length > YtMusic.activeDownloads
                                    implicitHeight: 24
                                    implicitWidth: clearLabel.implicitWidth + 16
                                    buttonRadius: Appearance.rounding.full
                                    onClicked: YtMusic.clearFinished()
                                    contentItem: StyledText {
                                        id: clearLabel
                                        horizontalAlignment: Text.AlignHCenter
                                        text: Translation.tr("Clear")
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: Appearance.colors.colSubtext
                                    }
                                }
                            }

                            ListView {
                                id: downloadList
                                Layout.fillWidth: true
                                implicitHeight: Math.min(contentHeight, 3 * 50 + 2 * spacing)
                                spacing: 4
                                clip: true
                                interactive: contentHeight > height
                                // Keys only, so progress updates re-bind rows instead of rebuilding them
                                model: ScriptModel {
                                    values: YtMusic.downloads.map(d => d.key)
                                }
                                delegate: Rectangle {
                                    id: dlRow
                                    required property string modelData
                                    readonly property var dl: YtMusic.downloads.find(d => d.key === dlRow.modelData) ?? null
                                    readonly property bool active: dl?.status === "downloading" || dl?.status === "processing"
                                    width: downloadList.width
                                    implicitHeight: 50
                                    radius: Appearance.rounding.verysmall
                                    color: Appearance.colors.colLayer1

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 6
                                        spacing: 10

                                        MaterialSymbol {
                                            text: {
                                                switch (dlRow.dl?.status) {
                                                case "done": return "check_circle";
                                                case "error": return "error";
                                                case "cancelled": return "cancel";
                                                case "processing": return "graphic_eq";
                                                default: return "downloading";
                                                }
                                            }
                                            fill: dlRow.dl?.status === "done" ? 1 : 0
                                            iconSize: 22
                                            color: dlRow.dl?.status === "error" ? Appearance.m3colors.m3error : dlRow.dl?.status === "done" ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 2
                                            StyledText {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                text: dlRow.dl?.title ?? ""
                                                color: Appearance.colors.colOnLayer1
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                            }
                                            StyledProgressBar {
                                                Layout.fillWidth: true
                                                visible: dlRow.dl?.status === "downloading"
                                                value: dlRow.dl?.percent ?? 0
                                                highlightColor: Appearance.colors.colPrimary
                                                trackColor: Appearance.colors.colSecondaryContainer
                                            }
                                            StyledText {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                color: dlRow.dl?.status === "error" ? Appearance.m3colors.m3error : Appearance.colors.colSubtext
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                text: {
                                                    const d = dlRow.dl;
                                                    if (!d)
                                                        return "";
                                                    switch (d.status) {
                                                    case "downloading":
                                                        return [`${Math.round(d.percent * 100)}%`, d.speed, d.eta ? Translation.tr("%1 left").arg(d.eta) : "", d.label].filter(s => s).join(" · ");
                                                    case "processing":
                                                        return Translation.tr("Converting & tagging… · %1").arg(d.label);
                                                    case "done":
                                                        return Translation.tr("Saved to ~/Music/YouTube · %1").arg(d.label);
                                                    case "cancelled":
                                                        return Translation.tr("Cancelled");
                                                    default:
                                                        return d.error;
                                                    }
                                                }
                                            }
                                        }

                                        IconButton {
                                            visible: dlRow.dl?.status === "done"
                                            size: 32
                                            iconName: "play_arrow"
                                            tooltip: Translation.tr("Play")
                                            colBackground: Appearance.colors.colPrimary
                                            colBackgroundHover: Appearance.colors.colPrimaryHover
                                            colRipple: Appearance.colors.colPrimaryActive
                                            iconColor: Appearance.colors.colOnPrimary
                                            onClicked: {
                                                const path = dlRow.dl.path;
                                                root.play(() => MusicLibrary.playFrom(path, [path]));
                                            }
                                        }
                                        IconButton {
                                            size: 32
                                            iconName: "close"
                                            tooltip: dlRow.active ? Translation.tr("Cancel") : Translation.tr("Dismiss")
                                            colBackground: ColorUtils.transparentize(Appearance.colors.colSecondaryContainer, 1)
                                            iconColor: Appearance.colors.colOnLayer1
                                            onClicked: {
                                                if (dlRow.active)
                                                    YtMusic.cancelDownload(dlRow.modelData);
                                                else
                                                    YtMusic.dismissDownload(dlRow.modelData);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
