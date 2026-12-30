"""One real world gate per workout boundary, including finish, in game render."""
import argparse
import json
import time
from pathlib import Path
from HeadEditorMcpTest import HeadSession
from McpHarness import GPULock, write_sim_fit
from RideRecoveryFocusMcpTest import NativeUI, wait_for

TITLE='Gate boundary regression'
WORKOUT='''<workout_file><author>REZVIVO test</author><name>Gate boundary regression</name>
<sportType>bike</sportType><workout><SteadyState Duration="24" Power="0.7"/>
<SteadyState Duration="24" Power="1.0"/><SteadyState Duration="24" Power="0.6"/>
</workout></workout_file>'''


def run(out):
    game=Path(__file__).resolve().parents[1]
    app=HeadSession(game,out/'profile',graphics={'fps_limit':60,'msaa':4})
    workouts=app.out/'accounts/0/workouts';workouts.mkdir(exist_ok=True)
    (workouts/'gate.zwo').write_text(WORKOUT,encoding='utf-8')
    fit=out/'sensor.fit';write_sim_fit(fit,seconds=240)
    samples=[];captured=set()
    with GPULock(),app:
        ui=NativeUI(app);app.setting('AudioMaster',0)
        app.setting('SimulationFitPath',str(fit));app.setting('SimulationUseRoute',False)
        app.setting('SimulationEnabled',True)
        app.call('dream.inspect',open=True,select=0)
        wait_for(lambda:app.call('dream.inspect'),lambda s:s.get('page',{}).get('ready'),150,'dream ready')
        app.call('dream.start')
        wait_for(lambda:app.call('perf.state'),lambda s:s.get('active') and s.get('prep_done'),180,'ride ready')
        app.call('sim.play');app.call('ride.start')
        app.call('camera.set_mode',mode='cinematic')
        app.call('property_set',object='camera.cinematic',path='AutoSwitch',value=False)
        app.call('property_set',object='camera.cinematic',path='Mode',value='cmMoto')
        wait_for(lambda:app.call('path.follow_state'),lambda s:s.get('distance',0)>10,30,'rider moving')
        app.call('app.screenshot',path=str(out/'rear-camera.png'),inline=False)
        ui.key(0x1B);app.call('app.switch_view',view='training');ui.click('WorkoutFilter3')
        controls=wait_for(ui.controls,lambda cs:any(c['caption']==TITLE for c in cs))
        card=next(c for c in controls if c['caption']==TITLE and c['name'].startswith('WorkoutDetails'))
        ui.click(card['name']);ui.click('StartDetailedWorkout')
        wait_for(lambda:app.call('workout.inspect'),lambda s:s['state']==2,20,'workout running')
        started=time.monotonic()
        while time.monotonic()-started<95:
            state=app.call('workout.inspect');samples.append(state)
            gate=state['gates'];up=gate['upcoming'];passed=gate['passed']
            assert gate['lead_seconds']==20,gate
            if up['visible']:
                assert 0<up['remaining']<=20 and up['initial_ahead_m']>=0,up
                assert up['correction_m']>=0,up
            assert not passed['visible'] and not passed['rendered'], 'A second gate was rendered behind the rider'
            assert up['rendered']==up['visible'] or up['opacity']<.001
            if up['visible'] and 2<up['remaining']<5:
                key='finish' if up['finish'] else 'interval-'+str(up['next_index'])
                if key not in captured:
                    app.call('app.screenshot',path=str(out/(key+'.png')),inline=False);captured.add(key)
            if state['state']==4:break
            time.sleep(.075)
        (out/'gates.json').write_text(json.dumps(samples,indent=2),encoding='utf-8')
        last=samples[-1];assert last['state']==4,last
        assert last['gates']['crossings']==3,last['gates']
        assert captured=={'interval-1','interval-2','finish'},captured
        for index in range(3):
            visible=[s for s in samples if s['index']==index and s['gates']['upcoming']['rendered']]
            assert visible and max(s['remaining'] for s in visible)>18, index
            assert all(s['gates']['upcoming']['next_index']==index+1 for s in visible)
            crossings=[s['gates'] for s in samples if s['gates']['crossings']==index+1]
            assert crossings and crossings[0]['last_plane_gap_m']<0.5,crossings[:1]
        assert not last['gates']['upcoming']['rendered']
        assert last['gates']['crossing_plane_error_m']<.002
        # The course was sealed before a workout was chosen. Its first
        # visible gate must already have the text and arch programs.
        library=app.call('camera.sample')['warmup']['shader_library']
        assert library['sealed'] and library['runtime_violations']==0,library
        assert any(s['gates']['upcoming'].get('render_y') is not None for s in samples)
        (out/'gate-shaders.json').write_text(json.dumps(library,indent=2),encoding='utf-8')
        app.call('app.screenshot',path=str(out/'finished.png'),inline=False)
        print('PASS three boundaries, single gate, finish and no trailing gate',flush=True)
        app.call('property_set',object='camera.cinematic',path='AutoSwitch',value=True)
        camera=[]
        for _ in range(10):
            camera.append(app.call('camera.sample'));time.sleep(.2)
        (out/'camera.json').write_text(json.dumps(camera,indent=2),encoding='utf-8')


if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--out',type=Path,required=True);a=p.parse_args()
    a.out=a.out.resolve();a.out.mkdir(parents=True,exist_ok=True);run(a.out)
