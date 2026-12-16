import { PGlite } from '@electric-sql/pglite';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const db=new PGlite();
await db.exec(`create role anon;create role authenticated;create schema auth;create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('test.uid',true),'')::uuid$$;grant usage on schema auth,public to authenticated;`);
await db.exec(readFileSync(new URL('./schema.sql',import.meta.url),'utf8'));
await db.exec(readFileSync(new URL('./evolution.sql',import.meta.url),'utf8'));
await db.exec(readFileSync(new URL('./evolution.sql',import.meta.url),'utf8')); // 再実行可能
const A='00000000-0000-4000-8000-000000000001',B='00000000-0000-4000-8000-000000000002';
await db.query("select set_config('test.uid',$1,false)",[A]);await db.exec('set role authenticated');
const ids=[];for(let i=0;i<3;i++)ids.push((await db.query("insert into public.test_profiles(display_name) values('test') returning id")).rows[0].id);
async function fails(fn,pattern){await assert.rejects(fn,pattern)}
await fails(()=>db.query("insert into public.test_profiles(display_name) values('four')"),/3人/);
async function action(a,c=null,code=null,id=ids[0]){return (await db.query('select public.miranoko_action($1,$2,$3,$4) as g',[id,a,c,code])).rows[0].g}
let g=await action('food');assert.equal(g.points,1);await fails(()=>action('food'),/もう/);
g=await action('personality','square');assert.equal(g.inspiration,1);assert.equal(g.points,1);
await fails(()=>action('personality','round'),/もう/);
await fails(()=>action('visit','round',A),/無効/);
await db.exec('reset role');const code=(await db.query("insert into public.miranoko_visit_codes(valid_until,points) values(now()+interval '1 hour',25) returning code")).rows[0].code;
await db.exec('set role authenticated');g=await action('visit','square',code);assert.equal(g.points,26);assert.equal(g.inspiration,4);await fails(()=>action('visit','round',code),/もう/);
await db.query("select set_config('test.uid',$1,false)",[B]);await fails(()=>action('state'),/操作できません/);assert.equal((await db.query('select * from public.test_profiles')).rows.length,0);
await db.query("select set_config('test.uid',$1,false)",[A]);await fails(()=>db.query('update public.miranoko_growth set points=999'),/permission denied/);
await fails(()=>db.query("insert into public.test_profiles(display_name,owner_id) values('spoof',$1)",[A]),/permission denied/);
await db.exec('reset role');await db.query("update public.miranoko_growth set points=30,started_at=now()-interval '2 days' where profile_id=$1",[ids[0]]);await db.exec('set role authenticated');g=await action('evolve');assert.equal(g.stage,'kids');assert.equal(g.shape,'square');
await fails(()=>action('evolve'),/まだ/);
await db.exec('reset role');await db.query("update public.miranoko_growth set points=120,started_at=now()-interval '13 days' where profile_id=$1",[ids[0]]);await db.exec('set role authenticated');g=await action('evolve');assert.equal(g.stage,'adult');assert.equal(g.shape,'square');
await db.exec('reset role');await db.query("insert into public.miranoko_growth(profile_id,points,started_at) values($1,30,now()-interval '2 days')",[ids[1]]);await db.exec('set role authenticated');await fails(()=>action('evolve',null,null,ids[1]),/同点/);g=await action('evolve','round',null,ids[1]);assert.equal(g.shape,'round');
await db.exec('reset role');await db.query("update public.miranoko_visit_codes set valid_until=now()-interval '1 second',valid_from=now()-interval '2 hours' where code=$1",[code]);await db.exec('set role authenticated');await fails(()=>action('visit','triangle',code,ids[1]),/無効/);
await db.close();console.log('PASS: 再実行、3人上限、本人制限、直接改変禁止、毎日制限、来館期限・重複、進化分岐・同点・年齢条件');
