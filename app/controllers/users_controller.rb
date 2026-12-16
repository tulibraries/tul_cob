# frozen_string_literal: true

class UsersController < ApplicationController
  MAX_LOAN_IDS_PER_REQUEST = 100

  include JsonLogger
  include ServerErrors
  # Note that order matters here:
  # QuikPay include must come AFTER ServerErrors include so that it can handle QuikPay specific errors.
  include QuikPay

  before_action :authenticate_user!, only: %i[account holds fines loans renew renew_selected]
  before_action :permit_renewal_parameters, only: %i[renew renew_selected]

  rescue_from ActionView::Template::Error,
    with: :no_account_found

  def account
    no_cache
    @user = current_user
    if @user.uid.nil?
      flash[:error] = "It may take a few days for your library account to be created. If you have questions about this please call 215-204-0744."
      redirect_to root_path
    else
      # Add total fines and other info to session so that we do not need to make extra call to Alma.
      session["total_fines"] = current_user.alma.total_fines
      session["can_pay_online?"] = current_user.can_pay_online?
    end
  end

  def holds
    holds = current_user.holds
    if holds.success?
      render partial: "users/holds_details", layout: nil, locals: { holds: }
    else
      render(
        partial: "users/account_data_error",
        locals: { colspan: 4 },
        status: :bad_gateway
      )
    end
  end

  def fines
    fines = current_user.fines
    if fines.success?
      render partial: "users/fines_details", layout: nil, locals: { fines: }
    else
      render(
        partial: "users/account_data_error",
        locals: { colspan: 4 },
        status: :bad_gateway
      )
    end
  end

  def loans
    loans = current_user.loans
    if loans.success?
      render partial: "users/loans_details", layout: nil, locals: { loans: }
    else
      render(
        partial: "users/account_data_error",
        locals: { colspan: 7 },
        status: :bad_gateway
      )
    end
  end

  def renew
    log = { type: "alma_user", uid: current_user.uid }
    lib_user = do_with_json_logger(log) { Alma::User.find(current_user.uid) }

    # Pass loan_id and loan status to view
    @loan_id = params[:loan_id]
    result = lib_user.renew_loan(@loan_id)
    @message = result.renewed? ? "RENEWED" : result.error_message

    respond_to do |format|
      format.js
    end
  end

  def renew_selected
    if params[:loan_ids].nil?
      redirect_to(users_account_path) && return
    else
      renew_results = current_user.renew_selected(params[:loan_ids])
      @renew_responses = multiple_renew_responses(renew_results, params[:loan_ids])
      logger.info "RENEWAL STATUS:"
      logger.info { @renew_responses.inspect }

      respond_to do |format|
        format.json do
          render json: @renew_responses.map { |response|
            response.merge(due_date_display: helpers.make_date(response[:due_date]))
          }
        end
        format.js
      end
    end
  end

  def renew_response(result, loan_id)
    {
      loan_id:,
      renewed:  result.renewed?,
      title:    result.item_title,
      due_date: result.due_date,
      message:  result.has_error? ? result.error_message : result.message
    }
  end

  def multiple_renew_responses(renew_results, loan_id_list)
    renew_results.map.with_index do |r, i|
      logger.debug "Multi Renewed: #{r.has_error? ? r.error_message : r.message}"
      renew_response(r, loan_id_list[i])
    end
  end

  def no_account_found(exception)
    error_code = JSON.parse(exception.message)
      .dig("errorList", "error")
      .first.fetch("errorCode", "") rescue nil

    Honeybadger.notify(exception.message) if error_code == "60101"
    flash[:notice] = "Your user account was not found."
    render "errors/internal_server_error"
  end

  private

    def params
      @permitted_renewal_params || super
    end
    public :params

    def permit_renewal_parameters
      permitted = params.permit(:loan_id, loan_ids: [])
      if permitted[:loan_ids]&.length.to_i > MAX_LOAN_IDS_PER_REQUEST
        render json: { error: "Too many loans selected for renewal" }, status: :bad_request
        return
      end

      @permitted_renewal_params = permitted
    end
end
