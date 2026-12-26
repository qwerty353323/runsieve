import sys,json,random,itertools,pathlib
if len(sys.argv)>1:sys.path.insert(0,sys.argv[1])
import pyarrow as pa, pyarrow.compute as pc
rng=random.Random(20261223)
def encode(xs):
 ends=[]; vals=[];total=0
 for key,rows in itertools.groupby(xs):
  total+=len(list(rows));ends.append(total);vals.append(key)
 return ends,vals
def ints(a):return '['+','.join(map(str,a))+']'
def opts(a):return '['+','.join('None' if x is None else 'Some('+str(x).lower()+')' for x in a)+']'
def col(a):
 e,v=encode(a);return '{ends:'+ints(e)+',values:'+opts(v)+'}'
cases=[]
for i in range(128):
 n=rng.randrange(0,20);aoff=rng.randrange(5);boff=rng.randrange(5)
 data=[rng.choice([None,1,1,2,-4]) for _ in range(n+aoff+rng.randrange(3))]
 mask=[rng.choice([None,False,True,True]) for _ in range(n+boff+rng.randrange(3))]
 for action,mode in [('drop','Drop'),('emit_null','EmitNull')]:
  expected=pc.filter(pa.array(data,pa.int32()).slice(aoff,n),pa.array(mask,pa.bool_()).slice(boff,n),null_selection_behavior=action).to_pylist()
  e,v=encode(expected)
  cases.append(f'///|\ntest "arrow {i} {action}" {{\n  let r = select_runs({col(data)}, {col(mask)}, data_offset={aoff}, mask_offset={boff}, length={n}, mode={mode}).unwrap()\n  assert_true(r.ends == {ints(e)} && r.values == {opts(v)})\n}}\n')
with open('arrow_wbtest.mbt','x',encoding='utf8',newline='\n') as f:f.write('\n'.join(cases))
print('PyArrow',pa.__version__,'generated',len(cases),'cases from 128 pairs; seed=20261223')
