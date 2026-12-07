class CalendarBlocksController < ApplicationController
  before_action :authenticate_user!
  before_action :set_calendar
  before_action :set_block, only: %i[edit update cancel release]

  def new
    @block = @calendar.calendar_blocks.new(user: current_user, kind: requested_kind)
    authorize @block
  end

  def edit
    authorize @block
  end

  def create
    authorize @calendar.calendar_blocks.new(user: current_user, kind: requested_kind)
    @block = booker.create(block_attributes)
    if @block.persisted?
      redirect_to @calendar, notice: notice_for(@block)
    else
      @overlaps = @block.overlapping_active.reservations.includes(:user) if confirm_needed?
      render :new, status: :unprocessable_content
    end
  end

  def update
    authorize @block
    @block = booker.update(@block, block_attributes)
    if @block.errors.empty?
      redirect_to @calendar, notice: 'The booking was updated.'
    else
      render :edit, status: :unprocessable_content
    end
  end

  def cancel
    authorize @block
    booker.cancel(@block, reason: params[:cancellation_reason])
    redirect_to @calendar, notice: @block.cancelled? ? 'The booking was cancelled.' : @block.errors.full_messages.to_sentence
  end

  def release
    authorize @block
    booker.release(@block)
    if @block.errors.empty?
      redirect_to @calendar, notice: 'The rest of that reservation is free.'
    else
      redirect_to @calendar, alert: @block.errors.full_messages.to_sentence
    end
  end

  private

  def set_calendar
    @calendar = ResourceCalendar.find_by!(slug: params.expect(:resource_calendar_slug))
  end

  def set_block
    @block = @calendar.calendar_blocks.find(params.expect(:id))
  end

  def booker
    CalendarBlockBooker.new(calendar: @calendar, actor: current_user)
  end

  def block_attributes
    params.expect(calendar_block: %i[starts_at ends_at note kind user_email show_name confirm_cancel])
  end

  def requested_kind
    return 'reservation' unless @calendar.trainer?(current_user)

    kind = params[:kind].presence || params.dig(:calendar_block, :kind)
    kind.to_s == 'maintenance' ? 'maintenance' : 'reservation'
  end

  def confirm_needed?
    @block.errors[:base].include?(CalendarBlockBooker::MESSAGES[:confirm])
  end

  def notice_for(block)
    block.maintenance? ? 'Maintenance was scheduled.' : 'Your reservation is booked.'
  end
end
