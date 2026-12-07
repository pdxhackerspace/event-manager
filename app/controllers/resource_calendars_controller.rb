class ResourceCalendarsController < ApplicationController
  before_action :set_calendar, only: %i[show edit update destroy archive ical out_of_service back_in_service]

  def index
    authorize ResourceCalendar
    @groups = policy_scope(ResourceCalendar).includes(:location).group_by do |calendar|
      calendar.group_name.presence || 'Other'
    end
  end

  def show
    authorize @calendar
    @week_start = week_start_param
    @days = (0..6).map { |offset| @week_start + offset }
    @view = params[:view].to_s == 'list' ? 'list' : 'grid'
    @trainers = @calendar.trainer_emails
    @blocks = blocks_for_week
    @unavailable = @calendar.blocking_occurrences(week_range)
    @training = @calendar.upcoming_training

    respond_to do |format|
      format.html
      format.json
    end
  end

  def ical
    authorize @calendar, :show?
    builder = IcalBuilder.new(host: request.host,
                              organization_name: @site_config&.organization_name,
                              name: @calendar.name,
                              publish: true)
    feed_blocks.each { |block| builder.add_block(block, viewer: nil) }

    respond_to do |format|
      format.ics { render plain: builder.to_ical, content_type: 'text/calendar' }
    end
  end

  def new
    @calendar = ResourceCalendar.new
    authorize @calendar
  end

  def edit
    authorize @calendar
  end

  def create
    @calendar = ResourceCalendar.new(calendar_params)
    authorize @calendar

    if @calendar.save
      redirect_to @calendar, notice: 'Equipment was added.'
    else
      render :new, status: :unprocessable_content
    end
  end

  def update
    authorize @calendar

    if @calendar.update(calendar_params)
      redirect_to @calendar, notice: 'Equipment was updated.'
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    authorize @calendar
    @calendar.destroy!
    redirect_to resource_calendars_path, notice: 'Equipment was deleted.'
  end

  def archive
    authorize @calendar, :archive?
    @calendar.update!(archived_at: Time.current)
    redirect_to resource_calendars_path, notice: 'Equipment was archived.'
  end

  def out_of_service
    authorize @calendar, :set_out_of_service?
    @calendar.update!(out_of_service_since: Time.current, out_of_service_note: params[:out_of_service_note].to_s.strip.presence)
    notify_out_of_service
    redirect_to @calendar, notice: 'This equipment is out of service. Existing reservations are kept.'
  end

  def back_in_service
    authorize @calendar, :set_out_of_service?
    @calendar.update!(out_of_service_since: nil, out_of_service_note: nil)
    redirect_to @calendar, notice: 'This equipment is back in service.'
  end

  private

  def set_calendar
    @calendar = ResourceCalendar.find_by!(slug: params.expect(:slug))
  end

  def notify_out_of_service
    window = Time.current...(7.days.from_now)
    @calendar.calendar_blocks.active.reservations
             .where('starts_at < ? AND ends_at > ?', window.end, window.begin)
             .includes(:user).find_each do |reservation|
      next if reservation.user&.email.blank?

      CalendarBlockMailer.out_of_service(reservation).deliver_later
    end
  end

  def feed_blocks
    window_end = 6.months.from_now
    @calendar.calendar_blocks.active
             .where('starts_at < ? AND ends_at > ?', window_end, Time.current)
             .includes(:user, :resource_calendar)
             .order(:starts_at)
  end

  def week_range
    @week_start.in_time_zone...((@week_start + 7).in_time_zone)
  end

  def blocks_for_week
    @calendar.calendar_blocks.active
             .where('starts_at < ? AND ends_at > ?', week_range.end, week_range.begin)
             .includes(:user)
             .order(:starts_at)
  end

  def week_start_param
    raw = params[:week].to_s
    date = raw.present? ? Date.iso8601(raw) : Time.zone.today
    date.beginning_of_week
  rescue ArgumentError
    Time.zone.today.beginning_of_week
  end

  def calendar_params
    params.expect(resource_calendar: %i[
                    name slug description group_name location_id location_blocking
                    user_groups trainer_groups require_all_user_groups visibility
                    slot_minutes max_duration_minutes max_advance_days max_open_reservations
                  ])
  end
end
