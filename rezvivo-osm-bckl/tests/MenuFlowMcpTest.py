"""Native input through Start, Routes, Training, settings and a second rider.

No account, radio or 3D load is needed. See RideRecoveryFocusMcpTest and
TrainingOnlyMcpTest for launch, recording, recovery and finish confirmations.
"""
import argparse
import ctypes
import json
from pathlib import Path
import tempfile
import time

from McpHarness import GameSession, GPULock
from RideRecoveryFocusMcpTest import NativeUI, assert_layout, wait_for


def resize(ui, w, h):
    rect = (ctypes.c_long * 4)()
    for _ in range(3):
        x, y = ui.size()
        if (x, y) == (w, h):
            break
        handle = ctypes.c_void_p(ui.hwnd)
        assert ui.user.GetWindowRect(handle, ctypes.byref(rect))
        assert ui.user.SetWindowPos(handle, 0, 0, 0, w+rect[2]-rect[0]-x,
                                    h+rect[3]-rect[1]-y, 0x0016)
        time.sleep(.28)
    assert ui.size() == (w, h), ui.size()


def exercise(app, out):
    ui = NativeUI(app)
    app.setting('AudioMaster', 0)

    def shown(name):
        return next((c for c in ui.controls() if c['name'] == name), None)

    def expect(name):
        return wait_for(lambda: shown(name), bool, description='visible '+name)

    def frame(name, *buttons):
        time.sleep(.25)
        state = ui.controls()
        app.call('app.screenshot', path=str(out / (name+'.png')), inline=False)
        (out / (name+'.json')).write_text(json.dumps(state, ensure_ascii=False, indent=2),
                                         encoding='utf-8')
        assert_layout(state, buttons, ui.size())

    resize(ui, 1280, 720)
    frame('start', 'QuickRide', 'ChooseRoute', 'RideInput', 'AboutRoute', 'FavoriteRoute',
          'TravelMode', 'QuickIntervals', 'Participants', 'Atmosphere', 'MenuProfile')
    assert any('Без записи' in c.get('caption', '') for c in ui.controls())
    resize(ui, 320, 568)
    frame('small-window', 'QuickRide', 'ChooseRoute', 'RideInput', 'AboutRoute', 'FavoriteRoute')
    assert any('W и S · Без записи' in c.get('caption', '') and
               not c['caption'].endswith(('...', '…')) for c in ui.controls())
    # A 150% wide layout can have fewer vertical UI units than a phone.
    # Check that scrolling is optional for the main action and record state.
    navigation = ('NavStart', 'NavRoutes', 'NavTraining', 'NavHistory',
                  'MenuDevicesStatus', 'MenuSettings', 'MenuProfile')
    for percent in (125, 150, 100):
        resize(ui, 1280, 720)
        ui.click('MenuSettings')
        ui.click('InterfaceScale'+str(percent))
        time.sleep(.25)
        ui.key(27)
        expect('QuickRide')
        if percent == 100:
            break
        for width, height in ((320, 568), (390, 844), (568, 320), (844, 390)):
            resize(ui, width, height)
            frame(f'home-{percent}-{width}', 'QuickRide', 'ChooseRoute', 'RideInput',
                  'AboutRoute', 'FavoriteRoute', *navigation)
            labels = [c.get('caption', '') for c in ui.controls()]
            assert 'Начать заезд' in labels and 'Сменить маршрут' in labels, labels
            assert any(t.endswith('Без записи') for t in labels), labels
            assert {'Параметры заезда','Параметры'}.intersection(labels), labels
            if width < height:
                assert {'Маршруты','Тренировки','История'}.issubset(labels), labels
    resize(ui, 1280, 720)

    def wait_details():
        wait_for(lambda: shown('RouteDetailMetrics'),
                 lambda x: x is not None and 'км' in x['caption'], 15, 'route length')
        return wait_for(lambda: shown('OfflineState'), lambda x: x is not None and x['caption'] in
                        ('Доступно офлайн', 'Может понадобиться интернет'), 30, 'route storage check')

    ui.click('AboutRoute')
    assert wait_details()['caption'] == 'Доступно офлайн'
    ui.key(27)
    ui.click('Atmosphere')
    for section in (1, 2, 3):
        choice = 'SceneChoice'+str(section)
        before = expect(choice)['caption']
        ui.click(choice)
        expect(choice+'0')
        if section == 2:
            ui.click('DismissSheet')
        else:
            ui.key(27)
        assert expect(choice)['caption'] == before
    ui.key(27)
    assert not shown('DismissSheet')
    ui.click('ChooseRoute')
    ui.click('RealRoads')
    ui.click('RouteInfo1')
    wait_details()
    assert expect('UseThisRoute')['enabled'] and expect('RideThisRoute')['enabled']
    frame('real-info', 'DismissSheet','UseThisRoute','RideThisRoute')
    ui.key(27)
    expect('RouteInfo1')
    ui.click('GameWorlds')
    ui.click('RouteFavorite1')
    ui.click('FavoriteRoutes')
    expect('RouteInfo1')
    assert not shown('RouteInfo2')
    ui.click('RouteSearch')
    for _ in range(3):
        ui.key(ord('Z'))
    wait_for(lambda: shown('RouteInfo1'), lambda x: not x, description='filtered list')
    for _ in range(3):
        ui.key(8)
    ui.click('GameWorlds')
    ui.click('RouteSelect2')
    expect('QuickRide')
    ui.click('ChooseRoute')
    ui.click('AllRoutes')
    resize(ui, 360, 660)
    frame('catalog', 'AllRoutes', 'RealRoads', 'GameWorlds', 'FavoriteRoutes', 'RouteSearch',
          'RouteFavorite1', 'ExploreMap', 'AddRoute')
    ui.click('NavTraining')
    frame('library', 'WorkoutSchedule', 'WorkoutPowerOptions', 'NewWorkoutMenu',
          'WorkoutSearch', 'PlanWorkout0')
    resize(ui, 1366, 768)
    ui.click('NewWorkoutMenu')
    ui.key(27)
    assert not shown('CreateIntervals')
    ui.click('NewWorkoutMenu')
    ui.click('CreateIntervals')
    assert expect('IntervalsDuration')['caption'] == '32:00'
    app.call('ui.edit', name='IntervalValue0', text='3')
    wait_for(lambda: expect('IntervalsDuration')['caption'], lambda x: x == '20:00',
             description='live interval preview')
    frame('preview', 'IntervalValue0', 'IntervalValue1', 'IntervalValue2',
          'IntervalValue3', 'IntervalValue4', 'SaveQuickIntervals')
    ui.key(27)
    assert not any((out / 'accounts').rglob('*.zwo'))
    ui.click('WorkoutDetails0')
    ui.click('PlanDetailedWorkout')
    ui.key(9)
    ui.key(13)
    expect('CancelWorkoutLaunch')
    resize(ui, 375, 790)
    frame('prompt', 'DeviceScan', 'DeviceAdvanced', 'Rider0Role0Devices', 'Rider0Role1Devices',
          'StartWithoutPower', 'CancelWorkoutLaunch')
    ui.click('DeviceAdvanced')
    frame('more', 'DevicesDone', 'TrainerGradeSensitivity', 'SimulationEnabled',
          'StartWithoutPower', 'CancelWorkoutLaunch')
    ui.key(27)
    expect('DeviceAdvanced')
    ui.click('CancelWorkoutLaunch')
    assert not shown('StartWithoutPower')
    assert not app.call('app.views_list')['ride_alive']
    resize(ui, 1280, 800)
    ui.click('Participants')
    ui.click('LocalRidersIncrease')
    ui.click('LocalRiderProfile2')
    expect('ProfileNickname')
    assert not shown('ProfileTabConnections')
    ui.key(27)
    ui.click('Participants')
    ui.click('LocalRidersDecrease')
    assert not shown('LocalRiderProfile2')
    ui.click('InviteFriend')
    expect('RoomSignIn')
    assert not shown('RoomCreate')
    ui.click('RoomSignIn')
    expect('LoginContinueBrowser')
    ui.key(27)
    expect('RoomSignIn')
    ui.key(27)
    ui.click('MenuSettings')
    ui.click('SettingsGraphics')
    expect('ToggleGraphicsPreview')
    assert not app.call('graphics.preview')['active']
    ui.key(27)
    expect('SettingsGraphics')
    ui.key(27)
    expect('QuickRide')
    resize(ui, 844, 390)
    frame('landscape', 'QuickRide', 'ChooseRoute', 'AboutRoute', 'FavoriteRoute', 'RideInput')
    assert not app.call('app.views_list')['ride_alive']


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--game', type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument('--out', type=Path)
    args = parser.parse_args()
    out = (args.out or Path(tempfile.mkdtemp(prefix='rezvivo-menu-'))).resolve()
    app = GameSession(args.game, out, graphics=dict(fps_limit=30, msaa=0))
    app.env.update(REZVIVO_TEST_NO_HARDWARE='1', REZVIVO_TEST_HIDDEN='1')
    path = out / 'settings.json'
    settings = json.loads(path.read_text())
    settings['ui']['language'] = 'ru'
    path.write_text(json.dumps(settings), encoding='utf-8')
    with GPULock(), app:
        exercise(app, out)
    print('PASS native menu, routes, workout preview, prompts, accounts, graphics, resizing', out)


if __name__ == '__main__':
    main()
