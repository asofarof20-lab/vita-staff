-- Daily shop settlement entered by the administrator after delivery.
create table if not exists public.vita_daily_shop_reports (
 id uuid primary key default gen_random_uuid(),
 report_date date not null,
 shop_id uuid not null references public.vita_shops(id),
 sales_rep_id uuid references public.vita_staff(user_id),
 total_amount numeric(12,2) not null check(total_amount > 0),
 returned_amount numeric(12,2) not null default 0 check(returned_amount >= 0),
 cash_amount numeric(12,2) not null default 0 check(cash_amount >= 0),
 debt_amount numeric(12,2) not null default 0 check(debt_amount >= 0),
 created_by uuid not null,
 created_at timestamptz not null default now(),
 unique(report_date,shop_id),
 check(round(total_amount,2)=round(returned_amount+cash_amount+debt_amount,2))
);
alter table public.vita_daily_shop_reports enable row level security;
drop policy if exists vita_daily_shop_reports_admin_read on public.vita_daily_shop_reports;
create policy vita_daily_shop_reports_admin_read on public.vita_daily_shop_reports for select to authenticated using (public.vita_is_admin());
revoke all on public.vita_daily_shop_reports from anon, authenticated;
grant select on public.vita_daily_shop_reports to authenticated;

create or replace function public.vita_admin_submit_daily_shop_report(
 p_shop_id uuid,p_report_date date,p_total numeric,p_returned numeric,p_cash numeric,p_debt numeric,p_note text default null
) returns uuid language plpgsql security definer set search_path=public as $$
declare v_report_id uuid; v_note text; v_sales_rep_id uuid;
begin
 if auth.uid() is null or not public.vita_is_admin() then raise exception 'Ежедневный отчёт может отправить только администратор'; end if;
 if p_report_date is null or p_shop_id is null then raise exception 'Укажите дату и магазин'; end if;
 if p_total is null or p_total<=0 or coalesce(p_returned,-1)<0 or coalesce(p_cash,-1)<0 or coalesce(p_debt,-1)<0 then raise exception 'Суммы должны быть неотрицательными, общий итог — больше нуля'; end if;
 if round(p_total,2)<>round(coalesce(p_returned,0)+coalesce(p_cash,0)+coalesce(p_debt,0),2) then raise exception 'Возврат + наличные + долг должны равняться общей сумме'; end if;
 select sales_rep_id into v_sales_rep_id from public.vita_shops where id=p_shop_id and active=true for update;
 if not found then raise exception 'Активный магазин не найден'; end if;
 v_note:=coalesce(nullif(trim(p_note),''),'Ежедневный отчёт от администратора');
 insert into public.vita_daily_shop_reports(report_date,shop_id,sales_rep_id,total_amount,returned_amount,cash_amount,debt_amount,created_by)
 values(p_report_date,p_shop_id,v_sales_rep_id,round(p_total,2),round(p_returned,2),round(p_cash,2),round(p_debt,2),auth.uid())
 returning id into v_report_id;
 insert into public.vita_shop_finances(shop_id,operation_type,amount,direction,note,created_by,change_reason)
 values(p_shop_id,'sale',round(p_total,2),'debit','Отчёт за '||p_report_date::text||': '||v_note,auth.uid(),'Администраторский ежедневный отчёт');
 if p_returned>0 then
  insert into public.vita_shop_finances(shop_id,operation_type,amount,direction,note,created_by,change_reason)
  values(p_shop_id,'return',round(p_returned,2),'credit','Возврат по отчёту за '||p_report_date::text,auth.uid(),'Возврат по ежедневному отчёту');
 end if;
 if p_cash>0 then
  insert into public.vita_shop_finances(shop_id,operation_type,amount,direction,payment_method,note,created_by,change_reason)
  values(p_shop_id,'payment',round(p_cash,2),'credit','cash','Наличные по отчёту за '||p_report_date::text,auth.uid(),'Наличные по ежедневному отчёту');
  insert into public.vita_staff_cash_movements(staff_id,movement_type,amount,recorded_by,note)
  values(auth.uid(),'collected',round(p_cash,2),auth.uid(),'Наличные по отчёту магазина за '||p_report_date::text);
 end if;
 update public.vita_shops set agent_visible=coalesce((select current_debt>0 from public.vita_shop_finance_summary where shop_id=p_shop_id),false) where id=p_shop_id;
 return v_report_id;
end; $$;
revoke all on function public.vita_admin_submit_daily_shop_report(uuid,date,numeric,numeric,numeric,numeric,text) from public, anon;
grant execute on function public.vita_admin_submit_daily_shop_report(uuid,date,numeric,numeric,numeric,numeric,text) to authenticated;
