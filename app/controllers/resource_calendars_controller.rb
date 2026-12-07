class ResourceCalendarsController < ApplicationController
  before_action :set_calendar, only: %i[show edit update destroy archive]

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

  private

  def set_calendar
    @calendar = ResourceCalendar.find_by!(slug: params.expect(:slug))
  end

  def blocks_for_week
    week_end = @week_start + 7
    @calendar.calendar_blocks.active
             .where('starts_at < ? AND ends_at > ?', week_end.in_time_zone, @week_start.in_time_zone)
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
