-- =====================================================================
-- MiniMart Stock — database setup for Supabase
-- Run this ONCE in Supabase: left menu "SQL Editor" -> New query ->
-- paste this whole file -> Run. It is safe to run again.
-- =====================================================================

-- ---------- Tables ----------
create table if not exists public.profiles (
  id   uuid primary key references auth.users on delete cascade,
  name text not null default '',
  role text not null default 'staff' check (role in ('admin','staff'))
);

create table if not exists public.products (
  code       text primary key,
  name       text not null,
  name_lo    text not null default '',
  cat        text not null default '',
  unit       text not null default '',
  cost       numeric not null default 0 check (cost >= 0),
  price      numeric not null default 0 check (price >= 0),
  reorder    int not null default 0 check (reorder >= 0),
  supplier   text not null default '',
  sample     boolean not null default false,
  qty        int not null default 0,
  sold       int not null default 0,
  expiry     date,
  updated_at timestamptz not null default now()
);

create table if not exists public.receipts (
  id         bigint generated always as identity primary key,
  no         text not null unique,
  created_at timestamptz not null default now(),
  pay        text not null,
  items      jsonb not null,
  total      numeric not null,
  staff      uuid references public.profiles(id) on delete set null
);

create table if not exists public.moves (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  code       text not null,
  type       text not null,
  qty        int not null,
  ref        text not null default '',
  staff      uuid references public.profiles(id) on delete set null
);

create table if not exists public.orders (
  no          text primary key,
  date        date not null default current_date,
  supplier    text not null,
  status      text not null default 'Open' check (status in ('Open','Received')),
  lines       jsonb not null,
  created_by  uuid references public.profiles(id) on delete set null,
  received_by uuid references public.profiles(id) on delete set null
);

create index if not exists receipts_created_idx on public.receipts (created_at);
create index if not exists moves_created_idx on public.moves (created_at);

-- ---------- Who is who ----------
create or replace function public.is_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid());
$$;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from profiles where id = auth.uid() and role = 'admin');
$$;

-- Every new login you create in Authentication -> Users becomes "staff".
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, name) values (new.id, split_part(new.email, '@', 1))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users for each row execute function public.handle_new_user();

-- Logins that already existed before this script ran.
insert into public.profiles (id, name)
  select id, split_part(email, '@', 1) from auth.users
  on conflict (id) do nothing;

-- ---------- Security rules (Row Level Security) ----------
alter table public.profiles enable row level security;
alter table public.products enable row level security;
alter table public.receipts enable row level security;
alter table public.moves    enable row level security;
alter table public.orders   enable row level security;

drop policy if exists "staff read profiles"  on public.profiles;
drop policy if exists "admin edit profiles"  on public.profiles;
create policy "staff read profiles" on public.profiles for select to authenticated using (public.is_staff());
create policy "admin edit profiles" on public.profiles for update to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "staff read products"  on public.products;
drop policy if exists "admin add products"   on public.products;
drop policy if exists "admin edit products"  on public.products;
drop policy if exists "admin delete products" on public.products;
create policy "staff read products"   on public.products for select to authenticated using (public.is_staff());
create policy "admin add products"    on public.products for insert to authenticated with check (public.is_admin());
create policy "admin edit products"   on public.products for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin delete products" on public.products for delete to authenticated using (public.is_admin());

drop policy if exists "staff read receipts" on public.receipts;
create policy "staff read receipts" on public.receipts for select to authenticated using (public.is_staff());

drop policy if exists "staff read moves" on public.moves;
create policy "staff read moves" on public.moves for select to authenticated using (public.is_staff());

drop policy if exists "staff read orders" on public.orders;
drop policy if exists "admin add orders"  on public.orders;
create policy "staff read orders" on public.orders for select to authenticated using (public.is_staff());
create policy "admin add orders"  on public.orders for insert to authenticated with check (public.is_admin());

-- ---------- Actions that change stock (run safely inside the database) ----------
-- A sale: checks stock, lowers it, records the receipt and the movements, all at once.
create or replace function public.record_sale(p_pay text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_no text; v_total numeric := 0; v_items jsonb := '[]'::jsonb;
  it jsonb; p products%rowtype; q int;
begin
  if not is_staff() then raise exception 'NOT_ALLOWED'; end if;
  if p_pay not in ('Cash','QR transfer') then raise exception 'BAD_PAYMENT'; end if;
  if p_items is null or jsonb_array_length(p_items) = 0 then raise exception 'EMPTY_SALE'; end if;
  v_no := 'R-' || to_char(now() at time zone 'Asia/Vientiane', 'YYMMDD-HH24MISS') || '-' || upper(substr(md5(random()::text), 1, 3));
  for it in select * from jsonb_array_elements(p_items) loop
    q := (it->>'qty')::int;
    if q is null or q <= 0 then raise exception 'BAD_QTY'; end if;
    select * into p from products where code = it->>'code' for update;
    if not found then raise exception 'UNKNOWN_PRODUCT:%', it->>'code'; end if;
    if p.qty < q then raise exception 'NOT_ENOUGH_STOCK:%', p.code; end if;
    update products set qty = qty - q, sold = sold + q, updated_at = now() where code = p.code;
    insert into moves (code, type, qty, ref, staff) values (p.code, 'Sale', -q, v_no, auth.uid());
    v_total := v_total + p.price * q;
    v_items := v_items || jsonb_build_object('code', p.code, 'qty', q, 'price', p.price);
  end loop;
  insert into receipts (no, pay, items, total, staff) values (v_no, p_pay, v_items, v_total, auth.uid());
  return jsonb_build_object('no', v_no, 'total', v_total);
end $$;

-- Goods received without an order (also used for opening stock).
-- Only the admin's cost price is saved; staff cannot change prices.
create or replace function public.receive_stock(p_code text, p_qty int, p_expiry date, p_cost numeric, p_ref text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_staff() then raise exception 'NOT_ALLOWED'; end if;
  if p_qty is null or p_qty <= 0 then raise exception 'BAD_QTY'; end if;
  update products set
    qty = qty + p_qty,
    expiry = coalesce(p_expiry, expiry),
    cost = case when p_cost is not null and is_admin() then p_cost else cost end,
    updated_at = now()
  where code = p_code;
  if not found then raise exception 'UNKNOWN_PRODUCT:%', p_code; end if;
  insert into moves (code, type, qty, ref, staff)
    values (p_code, 'Receive', p_qty, coalesce(nullif(p_ref, ''), 'No invoice'), auth.uid());
end $$;

-- A purchase order arrives: add every line to stock and close the order.
create or replace function public.receive_order(p_no text) returns void
language plpgsql security definer set search_path = public as $$
declare o orders%rowtype; l jsonb;
begin
  if not is_staff() then raise exception 'NOT_ALLOWED'; end if;
  select * into o from orders where no = p_no for update;
  if not found or o.status <> 'Open' then raise exception 'ORDER_NOT_OPEN'; end if;
  for l in select * from jsonb_array_elements(o.lines) loop
    update products set
      qty = qty + (l->>'qty')::int,
      cost = case when is_admin() then (l->>'cost')::numeric else cost end,
      updated_at = now()
    where code = l->>'code';
    insert into moves (code, type, qty, ref, staff) values (l->>'code', 'Receive', (l->>'qty')::int, p_no, auth.uid());
  end loop;
  update orders set status = 'Received', received_by = auth.uid() where no = p_no;
end $$;

revoke execute on function public.record_sale(text, jsonb) from public, anon;
revoke execute on function public.receive_stock(text, int, date, numeric, text) from public, anon;
revoke execute on function public.receive_order(text) from public, anon;
grant execute on function public.record_sale(text, jsonb) to authenticated;
grant execute on function public.receive_stock(text, int, date, numeric, text) to authenticated;
grant execute on function public.receive_order(text) to authenticated;

-- ---------- Live updates on every device ----------
do $$
declare t text;
begin
  foreach t in array array['products','receipts','moves','orders'] loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;

-- ---------- Example products (delete them in the app when you add your own) ----------
insert into public.products (code, name, name_lo, cat, unit, cost, price, reorder, supplier, sample, qty, expiry) values
 ('100001','Drinking water 600 ml','ນ້ຳດື່ມ 600 ml','Drinks','bottle',2500,4000,24,'Pure Water Co.',true,86,current_date+300),
 ('100002','Instant noodles, pork','ໝີ່ກຶ່ງສຳເລັດຮູບ ລົດໝູ','Dry food','pack',3000,5000,40,'ABC Trading',true,140,current_date+180),
 ('100003','Energy drink 150 ml','ເຄື່ອງດື່ມບຳລຸງກຳລັງ 150 ml','Drinks','bottle',5000,8000,24,'ABC Trading',true,60,current_date+200),
 ('100004','Potato chips 50 g','ມັນຝຣັ່ງທອດ 50 g','Snacks','bag',6000,10000,20,'Snack House',true,48,current_date+90),
 ('100005','Fresh milk 1 L','ນົມສົດ 1 L','Dairy','carton',14000,18000,12,'Dairy Farm Ltd',true,9,current_date+6),
 ('100006','Sliced bread','ເຂົ້າຈີ່ແຜ່ນ','Bakery','loaf',9000,12000,10,'City Bakery',true,6,current_date+3),
 ('100007','Chocolate wafer','ເວເຟີຊັອກໂກແລັດ','Snacks','pack',4000,7000,15,'Snack House',true,35,current_date+25),
 ('100008','Eggs, 10 pack','ໄຂ່ໄກ່ 10 ໜ່ວຍ','Fresh','pack',18000,24000,10,'Green Farm',true,22,current_date+14),
 ('100009','Yogurt cup','ໂຢເກີດ','Dairy','cup',5000,8000,12,'Dairy Farm Ltd',true,14,current_date+5),
 ('100010','Cooking oil 1 L','ນ້ຳມັນພືດ 1 L','Dry food','bottle',22000,28000,8,'ABC Trading',true,15,current_date+400),
 ('100011','Toilet paper, 6 rolls','ເຈ້ຍອະນາໄມ 6 ມ້ວນ','Household','pack',20000,26000,10,'Home Supply',true,30,null),
 ('100012','Instant coffee 3-in-1, box','ກາເຟ 3in1 (ກັບ)','Drinks','box',32000,40000,8,'ABC Trading',true,25,current_date+240),
 ('100013','Jasmine rice 5 kg','ເຂົ້າຫອມມະລິ 5 kg','Dry food','bag',65000,80000,6,'Rice Mill Co.',true,18,current_date+365),
 ('100014','Laundry powder 900 g','ຜົງຊັກຟອກ 900 g','Household','bag',25000,32000,6,'Home Supply',true,0,null),
 ('100015','Fish sauce 700 ml','ນ້ຳປາ 700 ml','Dry food','bottle',12000,16000,8,'ABC Trading',true,3,current_date+500),
 ('100016','Toothpaste 160 g','ຢາຖູແຂ້ວ 160 g','Personal care','tube',15000,20000,6,'Home Supply',true,20,current_date+700),
 ('100017','Shampoo 340 ml','ແຊມພູ 340 ml','Personal care','bottle',30000,38000,5,'Home Supply',true,12,current_date+700),
 ('100018','Lager beer 330 ml can','ເບຍກະປ໋ອງ 330 ml','Drinks','can',9000,12000,24,'ABC Trading',true,72,current_date+150)
on conflict (code) do nothing;

-- =====================================================================
-- AFTER you create your own login (Authentication -> Users -> Add user),
-- make yourself ADMIN: change the email below to yours, select ONLY
-- these lines, and press Run.
--
-- update public.profiles set role = 'admin', name = 'Owner'
-- where id = (select id from auth.users where email = 'your-email@example.com');
--
-- To set a staff member's display name:
-- update public.profiles set name = 'Noy'
-- where id = (select id from auth.users where email = 'staff-email@example.com');
-- =====================================================================
