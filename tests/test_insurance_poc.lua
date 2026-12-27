local T=dofile((arg[0]:match('^(.*)[/\\]') or '.')..'/testlib.lua')
local L=require('earthFreight/policyLedger')
local Q=require('earthFreight/repairRequest')
local s,p=L.new(0),{balance=1000000,licence={class='MC'}}
s.confirmed=true
local units={{key='truck:1',id=1},{key='tow:2',id=2}}
local function repair(cost,full,job,class)
  p.licence.class=require('earthFreight/licence').CLASSES[class or 1].id
  s.damage[units[1].key]={raw=9000,cost=cost,plan=s.plan,job=job}
  s.damage[units[2].key]={raw=100,cost=0,plan=s.plan,job=job}
  local id=L.request(s,units)
  T.eq(L.request(s,units),id,'one request')
  local q=Q.summary(s,units,p.balance,class or 1)
  T.check(L.post(s,p,q,full),'posted')
  local balance,score=p.balance,s.score
  local _,created=L.post(s,p,q,full)
  T.check(not created and balance==p.balance and score==s.score,'idempotent')
  T.check(L.valid(s),'valid journal')
  T.check(Q.summary(L.migrate(s),units).retry,'resume approval')
  s.damage={}
  return q
end
T.eq(repair(400,true).points,0,'self funded')
T.check(not L.post(s,p,{id=s.seq+1,cost=0,plan=s.plan,charge=0,units={}}) and s.score==20,'zero damage cannot post')
p.balance=300
T.eq(repair(300).points,0,'ordinary payment')
p.balance=100
local small=repair(300)
T.check(small.charge==100 and small.waived==200 and small.points==1 and p.balance==0,'assistance')
p.balance=200
local large=repair(3000)
T.check(large.charge==200 and large.waived==300 and large.insurer==2500 and p.balance==0,'excess waiver')
p.balance=246446
L.start(s,p,260)
local id=s.job.id
T.eq(repair(6720,true,id).points,0,'full over cap')
T.check(p.balance==246446-6720 and s.job.cut==0,'full outside allowance')
T.eq(repair(6720,false,id).charge,130,'first commercial')
local free=repair(6720,false,id)
T.check(free.charge==0 and free.points==1,'cap exhausted')
T.eq(L.close(s,p,id,false),130,'delivery')
T.eq(L.close(s,p,id,false),0,'duplicate delivery')
for _,cancel in ipairs({true,false}) do
  p.balance=3000
  L.start(s,p,100000)
  local j=s.job.id
  local q=repair(20000,false,j,6)
  T.eq(q.charge,15000,'held HR')
  if cancel then p.balance=p.balance-1000 end
  T.eq(L.close(s,p,j,cancel),15000,'contributions')
  T.eq(p.balance,cancel and 0 or 3000,'end cash')
  T.eq(s.account[#s.account].waived,cancel and 13000 or 0,'no debt')
end
p.balance=0
L.start(s,p,5000)
local q=repair(300,false,s.job.id)
T.check(q.charge==300 and q.points==1 and s.job.cut==300,'below excess deferred')
L.close(s,p,s.job.id,true)
T.check(L.freight({pickup=true,pay=20}) and L.freight({freight=true,pay=10}),'commercial')
T.check(not L.freight({mayday=true,freight=true,pay=5}) and not L.freight({trial=true,freight=true,pay=5}),'free roam')
L.start(s,p,80)
repair(9000,false,s.job.id)
T.eq(s.job.cut,40,'commercial cap applies to earlier damage')
s.score=1
T.check(repair(1).downgraded and s.score==10,'downgrade')
L.promoted(s)
T.eq(s.score,14,'promotion')
L.drive(s,p,100,1)
T.eq(s.score,15,'clean')
L.elapsed(s,86400)
T.eq(s.score,16,'daily')
local legacy=L.new(0)
legacy.version,legacy.windows=1,{truck={km=10,used=700}}
legacy.damage.truck=750
legacy.repairs=351
L.migrate(legacy)
T.check(L.valid(legacy) and not legacy.windows and legacy.damage.truck.cost==750 and legacy.repairs==351,'migration preserves liabilities')
T.eq(L.migrate(legacy).repairs,351,'migration idempotent')
local stored=L.new(0)
for _,u in ipairs(units) do stored.damage[u.key]={raw=75,plan=stored.plan} end
local shared=L.request(stored,units)
T.check(L.request(stored,{units[1]})~=shared and stored.damage[units[2].key].request==shared,'split unpaid request')
T.check(not Q.summary(stored,{{key='truck:other',id=3}}).units,'vehicle switch')
L.close(s,p,s.job.id,false)
L.start(s,p,40000)
local j=s.job.id
p.balance=10000
local cash=p.balance
repair(900,true,j)
repair(3000,nil,j)
T.eq(L.close(s,p,j,false),500,'prepaid excluded from delivery')
T.eq(p.balance,cash-900,'self-funded exactly once')
p.balance=3
L.start(s,p,500)
repair(1000,nil,s.job.id)
L.close(s,p,s.job.id,true)
T.eq(s.repairs,0,'shortfall waived')
s.score=1
local q=repair(1)
T.check(q.downgraded and s.score==10,'separate claim can downgrade again')
local fresh=L.new(0)
local driver={balance=500000,licence={class='HR'}}
for _,original in ipairs({5000,20000,40000,100000}) do
  fresh.damage[units[1].key]={cost=original,raw=1234,plan=fresh.plan}
  L.request(fresh,units)
  local quote=Q.summary(fresh,units,driver.balance,6,true)
  T.eq(quote.cost,original/2,'base discount')
  T.eq(quote.charge,math.min(15000,original/2),'excess after discount')
  T.eq(Q.summary(fresh,units,driver.balance,6,false).cost,original,'no permanent discount')
  T.check(not L.post(fresh,driver,quote,true,false),'stale location rejected')
  local cash=driver.balance
  T.check(L.post(fresh,driver,quote,true,true) and driver.balance==cash-original/2 and fresh.score==20,'full discounted once')
end
fresh.damage={}
L.start(fresh,driver,12000)
for i,u in ipairs(units) do fresh.damage[u.key]={cost=20000,raw=2000,plan=fresh.plan,job=fresh.job.id} end
L.request(fresh,units)
local both=Q.summary(fresh,units,driver.balance,6,true)
T.check(both.original==40000 and both.cost==20000 and both.charge==6000,'combined base before commercial')
T.check(L.post(fresh,driver,both,false,true) and fresh.job.cut==6000 and fresh.score==19,'one allocation')
T.done('Insurance Core accounting')
