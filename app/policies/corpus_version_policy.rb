class CorpusVersionPolicy < ApplicationPolicy

  # On fait une méthode par action, qui répond vrai pour un admin et faux sinon.
  # ps : Une méthode non écrite refuse tout le monde (admin compris)

  def index?
    user.admin?
  end

  def create?
    user.admin?
  end

  # new? suit create? tout seul (ApplicationPolicy)
  def show?
    user.admin?
  end

  def preview?
    user.admin?
  end

  def launch?
    user.admin?
  end

  def waiting?
    user.admin?
  end

  def resume?
    user.admin?
  end

  def progress?
    user.admin?
  end

  class Scope < ApplicationPolicy::Scope
    # NOTE: Be explicit about which records you allow access to!
    # def resolve
    #   scope.all
    # end
  end
end
